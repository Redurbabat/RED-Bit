#include <metal_stdlib>
using namespace metal;

// Fließender Player-Hintergrund aus den Coverfarben (ersetzt Canvas plus
// bildschirmfüllende Unschärfe). Vier weiche Farbflecken auf einer Grundfarbe,
// von oben nach unten leicht abgedunkelt. `mixT` blendet von der alten zur
// neuen Palette, `sharp` (Unschärfe reduzieren) gibt klare Kanten.

static float coverWashWeight(float2 p, float2 c, float r, float sharp) {
    float d = length(p - c) / r;
    float soft = 1.0 - smoothstep(0.0, 1.0, d);
    float hard = 1.0 - smoothstep(0.48, 0.52, d);
    return mix(soft * soft, hard, sharp) * 0.85;
}

[[ stitchable ]] half4 coverWash(
    float2 position, half4 color, float2 size, float phase, float mixT, float sharp,
    half4 base0, half4 a0, half4 a1, half4 a2, half4 a3,
    half4 base1, half4 b0, half4 b1, half4 b2, half4 b3
) {
    const float2 anchors[4] = { float2(0.20, 0.25), float2(0.80, 0.20), float2(0.75, 0.80), float2(0.25, 0.75) };
    const float speeds[4] = { 1.0, -0.7, 0.85, -1.15 };
    float t = clamp(mixT, 0.0, 1.0);
    half4 olds[4] = { a0, a1, a2, a3 };
    half4 news[4] = { b0, b1, b2, b3 };

    float3 rgb = float3(mix(base0, base1, half(t)).rgb);
    float radius = max(size.x, size.y) * 0.62 * 1.3;
    for (int i = 0; i < 4; i++) {
        float fi = float(i);
        float2 c = float2(
            (anchors[i].x + 0.16 * cos(phase * speeds[i] + fi * 1.7)) * size.x,
            (anchors[i].y + 0.16 * sin(phase * speeds[i] * 0.9 + fi * 2.3)) * size.y
        );
        float4 blob = float4(mix(olds[i], news[i], half(t)));
        float w = coverWashWeight(position, c, radius, sharp) * blob.a;
        float3 straight = blob.a > 0.001 ? blob.rgb / blob.a : float3(0.0);
        rgb = mix(rgb, straight, w);
    }
    float shade = 0.10 + 0.28 * clamp(position.y / max(size.y, 1.0), 0.0, 1.0);
    rgb *= (1.0 - shade);
    // Feines Rauschen gegen Farbstufen in großen Verläufen.
    float noise = fract(sin(dot(position, float2(12.9898, 78.233))) * 43758.5453) - 0.5;
    rgb += noise / 255.0;
    return half4(half3(rgb), 1.0h);
}
