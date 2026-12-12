package com.music.redbit.data.innertube
import com.music.redbit.data.DebugLog
import com.metrolist.innertubex.extraction.StreamResolveException
import com.music.redbit.data.http.ProbeResult
import com.music.redbit.data.http.RawHttpBytes
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.serialization.json.*
import kotlin.concurrent.atomics.AtomicReference
import kotlin.concurrent.atomics.ExperimentalAtomicApi
import kotlin.time.TimeMark
import kotlin.time.TimeSource
import kotlin.time.Duration.Companion.seconds

/** Maintained upstream extraction, with account-scoped coalescing and short-lived media URLs. */
@OptIn(ExperimentalAtomicApi::class)
object StreamResolver {
    data class ResolvedStream(val url: String, val kbps: Int, val mimeType: String,
                              val headers: Map<String, String>, val loudnessDb: Double? = null,
                              val durationSeconds: Long? = null, val clientName: String = "unknown")
    class PermanentlyUnplayableException(reason: String) : Exception(reason)
    private class Resolved(val stream: ResolvedStream, val generation: Long, val at: TimeMark)
    private val recent = CowMap<String, Resolved>()
    private data class Flight(val job: Deferred<ResolvedStream>, val waiters: Int)
    private val inFlight = CowMap<String, Flight>()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    // A download and queue warmup may each resolve many unrelated tracks. Keep
    // one background lookup active without making a tapped song wait for it.
    private val backgroundSlot = Semaphore(1)
    internal var extraction: suspend (String, Int) -> ResolvedStream? = { id, ceiling -> UpstreamPlaybackExtractor.extract(id, ceiling) }

    internal suspend fun resolveBackground(videoId: String, maxKbps: Int, generation: Long): ResolvedStream? =
        backgroundSlot.withPermit {
            Innertube.checkSession(generation)
            resolve(videoId, maxKbps)
        }

    suspend fun resolve(videoId: String, maxKbps: Int = Int.MAX_VALUE): ResolvedStream? {
        val generation = Innertube.sessionGeneration
        val key = "$generation|$videoId|$maxKbps"
        recent.snapshot()[key]?.takeIf { it.at.elapsedNow() < 20.seconds }?.let { return it.stream }
        if (Innertube.cookie == null && botCheckedUntil.load()?.hasNotPassedNow() == true) {
            throw BotCheckException()
        }
        val candidate = scope.async(start = CoroutineStart.LAZY) {
            Innertube.checkSession(generation)
            val stream = try {
                extraction(videoId, maxKbps)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                // Classify only an actual extractor response. An extra anonymous
                // ANDROID_VR request can falsely label unrelated or signed-in
                // failures as a network-wide bot check.
                if (e is StreamResolveException && e.reason == StreamResolveException.Reason.BOT_CHECKED) {
                    Innertube.checkSession(generation)
                    if (Innertube.cookie == null) rememberBotCheck()
                    throw BotCheckException()
                }
                throw e
            } ?: error("No playable stream for $videoId")
            Innertube.checkSession(generation)
            // Validate on the first bounded media range, which is also the
            // first request capable of producing sound. A separate probe
            // duplicated the CDN round trip and could validate a different
            // URL path from the one the downloader actually consumed.
            stream
        }
        var selected = candidate
        inFlight.update { map ->
            val existing = map[key]
            if (existing == null) { selected = candidate; map[key] = Flight(candidate, 1) }
            else { selected = existing.job; map[key] = existing.copy(waiters = existing.waiters + 1) }
        }
        if (selected !== candidate) candidate.cancel()
        selected.start()
        try {
            val stream = selected.await()
            Innertube.checkSession(generation)
            recent.update { map ->
                if (map.size >= 32) map.clear()
                map[key] = Resolved(stream, generation, TimeSource.Monotonic.markNow())
            }
            return stream
        } finally {
            var abandoned: Deferred<ResolvedStream>? = null
            inFlight.update { map ->
                val flight = map[key]
                if (flight?.job === selected) {
                    if (flight.waiters <= 1) { map.remove(key); abandoned = flight.job }
                    else { map[key] = flight.copy(waiters = flight.waiters - 1); abandoned = null }
                }
            }
            abandoned?.cancel()
        }
    }
    /** Only a bot check reported by an attempted playback client triggers guest backoff.
     * Signed-in sessions must not inherit an anonymous client's refusal.
     */
    class BotCheckException : IllegalStateException(
        "YouTube asks this network to sign in to confirm it is not a bot"
    )
    private val botCheckedUntil = AtomicReference<TimeMark?>(null)
    private val BOT_CHECK_BACKOFF = 120.seconds

    private fun rememberBotCheck() {
        botCheckedUntil.store(TimeSource.Monotonic.markNow() + BOT_CHECK_BACKOFF)
        DebugLog.w("YouTube reported a bot check during playback; backing off guest requests for ${BOT_CHECK_BACKOFF.inWholeSeconds}s")
    }

    fun onSessionChanged() {
        inFlight.snapshot().values.forEach { it.job.cancel() }; inFlight.clear(); recent.clear()
        botCheckedUntil.store(null)
        DebugLog.d("session changed; cleared upstream resolver flights and media URLs")
    }
    fun forgetPlaybackUrl(videoId: String) {
        recent.update { map -> map.entries.removeAll { it.key.split("|").getOrNull(1) == videoId } }
    }

    fun onPlaybackRefused(url: String, responseCode: Int, excludeClient: Boolean = false) {
        if (responseCode !in setOf(403, 404, 410)) return
        recent.update { map -> map.entries.removeAll { it.value.stream.url == url } }
        UpstreamPlaybackExtractor.onRefused(url, excludeClient = excludeClient)
        DebugLog.w("served media URL refused; next resolution will use fresh upstream extraction")
    }
    /**
     * Ob eine Ablehnung mitten im Titel den Client sperren soll, der die URL ausgab.
     *
     * Die erste Ablehnung ist oft nur eine abgelaufene URL; derselbe Client liefert
     * dann eine funktionierende neue. Wird aber schon die neu ausgegebene URL wieder
     * abgelehnt, scheitert dieser Client an dem Titel (Gerätelog 12.12.2026:
     * `VISIONOS…nopo` dreimal an Byte 1179648 abgelehnt). Dann muss der nächste
     * Versuch über einen anderen Client laufen.
     */
    fun midTrackRefusalExcludesClient(remintsSoFar: Int): Boolean = remintsSoFar > 0

    /** See [UpstreamPlaybackExtractor.rebuildSession]; also drops this track's remembered URLs. */
    suspend fun rebuildSession(videoId: String) {
        recent.update { map -> map.entries.removeAll { it.key.split("|").getOrNull(1) == videoId } }
        UpstreamPlaybackExtractor.rebuildSession(videoId)
        DebugLog.w("$videoId: every client refused; rebuilt the extraction session")
    }
    fun onFirstRangeRejected(url: String, responseCode: Int, excludeClient: Boolean) {
        recent.update { map -> map.entries.removeAll { it.value.stream.url == url } }
        UpstreamPlaybackExtractor.onRefused(url, excludeClient = excludeClient)
        DebugLog.w("first media range rejected (HTTP $responseCode); retrying upstream extraction")
    }
    internal class AudioFormat(
        val url: String?,
        val signatureCipher: String?,
        val mimeType: String,
        val kbps: Int,
    )

    /** Playable renditions within the selected data budget, ranked by codec tier.
     * Broken cipher solving makes unciphered formats preferable within that
     * budget; it never authorizes silently downloading an over-budget stream.
     */
    internal fun rankForPlayback(response: JsonObject, maxKbps: Int, signatureBroken: Boolean = SignatureSolver.isBroken): List<AudioFormat> {
        val within = audioFormats(response).filter {
            (it.kbps > 0 && it.kbps <= maxKbps) || (it.kbps == 0 && maxKbps == Int.MAX_VALUE)
        }
        val uncipheredFirst = compareByDescending<AudioFormat> { it.url != null }
        val fidelity = compareByDescending<AudioFormat> {
            if (it.mimeType.contains("opus", ignoreCase = true) && it.kbps >= 128) 2
            else if (it.kbps >= 192) 2 else if (it.kbps >= 96) 1 else 0
        }.thenByDescending { it.mimeType.contains("opus", ignoreCase = true) }
            .thenByDescending { it.kbps }.then(uncipheredFirst)
        return within.sortedWith(if (signatureBroken) uncipheredFirst.then(fidelity) else fidelity)
    }

    private fun audioFormats(response: JsonObject): List<AudioFormat> {
        val streamingData = response["streamingData"] as? JsonObject ?: return emptyList()
        val adaptive = (streamingData["adaptiveFormats"] as? JsonArray).orEmpty()
        val legacy = (streamingData["formats"] as? JsonArray).orEmpty()
        return (adaptive + legacy).filterIsInstance<JsonObject>().mapNotNull { it.toAudioFormat() }
    }

    /**
     * How many formats the response held, playable or not.
     *
     * For the line that says what a client did *not* give us. Counting the audio
     * entries here would make the number agree with the filter and say nothing; the
     * useful number is what arrived.
     */
    private fun countFormats(response: JsonObject): Int {
        val streamingData = response["streamingData"] as? JsonObject ?: return 0
        val adaptive = (streamingData["adaptiveFormats"] as? JsonArray).orEmpty()
        val legacy = (streamingData["formats"] as? JsonArray).orEmpty()
        return adaptive.size + legacy.size
    }

    /**
     * Audio-only, or muxed MP4 that still carries AAC — the remaining guest format
     * when adaptive audio is SABR-only.
     */
    private fun JsonObject.toAudioFormat(): AudioFormat? {
        val mime = (get("mimeType") as? JsonPrimitive)?.contentOrNull ?: return null
        val audioOnly = mime.startsWith("audio/")
        val muxedAac = mime.startsWith("video/mp4") && mime.contains("mp4a", ignoreCase = true)
        if (!audioOnly && !muxedAac) return null
        // AAC and Opus are both supported by the Apple native decoder.
        val url = (get("url") as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() }
        val cipher = (get("signatureCipher") as? JsonPrimitive)?.contentOrNull
            ?: (get("cipher") as? JsonPrimitive)?.contentOrNull
        if (url == null && cipher == null) return null
        val bps = (get("bitrate") as? JsonPrimitive)?.intOrNull ?: 0
        return AudioFormat(url, cipher, mime, (bps / 1000).coerceAtLeast(0))
    }

}

/** Reject ignored Range requests: accepting a bounded 200 body would truncate audio. */
internal fun validateFirstMediaRange(response: RawHttpBytes, expectedMimeType: String? = null): ByteArray {
    val bytes = response.body ?: ByteArray(0)
    val verdict = ProbeResult(
        status = response.status,
        contentType = response.contentType,
        bodyArrived = bytes.isNotEmpty(),
    ).classify(expectedMimeType)
    if (response.status != 206 || verdict != ProbeVerdict.OK || bytes.size < MIN_FIRST_RANGE_BYTES) {
        throw InvalidFirstMediaRangeException(response.status,
            "Invalid first media range: HTTP ${response.status}, content-type ${response.contentType ?: "missing"}"
        )
    }
    return bytes
}

internal const val MIN_FIRST_RANGE_BYTES = 4 * 1024
internal class InvalidFirstMediaRangeException(val responseCode: Int, message: String) : Exception(message)

@OptIn(ExperimentalAtomicApi::class)
private class CowMap<K : Any, V : Any> {

    private val ref = AtomicReference<Map<K, V>>(emptyMap())

    fun snapshot(): Map<K, V> = ref.load()

    fun update(block: (MutableMap<K, V>) -> Unit) {
        while (true) {
            val current = ref.load()
            val next = LinkedHashMap(current)
            block(next)
            if (ref.compareAndSet(current, next)) return
        }
    }

    fun clear() {
        ref.store(emptyMap())
    }
}
