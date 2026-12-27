#version 460 core

#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uTime;
uniform float uMotionScale;
uniform vec3 uColorA;
uniform vec3 uColorB;
uniform vec3 uColorC;
uniform float uTextureMix;
uniform float uTextureWeight;
uniform float uIntroAlpha;
uniform sampler2D uArtwork;
uniform sampler2D uArtworkPrev;

out vec4 fragColor;

vec2 rotate2d(vec2 p, float angle) {
  float c = cos(angle);
  float s = sin(angle);
  return mat2(c, -s, s, c) * p;
}

// WebGL (GL_NEAREST) 環境でも正方形モザイクを出さない手動バイリニア補間
vec3 sampleBilinear(vec2 uv, bool usePrev) {
  const float texSize = 256.0;
  vec2 clamped = clamp(uv, 0.01, 0.99);
  vec2 texelPos = clamped * texSize - 0.5;
  vec2 base = floor(texelPos);
  vec2 f = texelPos - base;

  vec2 uv00 = clamp((base + vec2(0.5, 0.5)) / texSize, 0.005, 0.995);
  vec2 uv10 = clamp((base + vec2(1.5, 0.5)) / texSize, 0.005, 0.995);
  vec2 uv01 = clamp((base + vec2(0.5, 1.5)) / texSize, 0.005, 0.995);
  vec2 uv11 = clamp((base + vec2(1.5, 1.5)) / texSize, 0.005, 0.995);

  vec3 c00 = usePrev ? texture(uArtworkPrev, uv00).rgb : texture(uArtwork, uv00).rgb;
  vec3 c10 = usePrev ? texture(uArtworkPrev, uv10).rgb : texture(uArtwork, uv10).rgb;
  vec3 c01 = usePrev ? texture(uArtworkPrev, uv01).rgb : texture(uArtwork, uv01).rgb;
  vec3 c11 = usePrev ? texture(uArtworkPrev, uv11).rgb : texture(uArtwork, uv11).rgb;

  return mix(mix(c00, c10, f.x), mix(c01, c11, f.x), f.y);
}

vec3 sampleRichBlur(vec2 uv, bool usePrev) {
  const float r = 0.09;
  vec3 sum = sampleBilinear(uv, usePrev) * 0.36;
  sum += sampleBilinear(uv + vec2( r,  r), usePrev) * 0.16;
  sum += sampleBilinear(uv + vec2(-r,  r), usePrev) * 0.16;
  sum += sampleBilinear(uv + vec2( r, -r), usePrev) * 0.16;
  sum += sampleBilinear(uv + vec2(-r, -r), usePrev) * 0.16;
  return sum;
}

void main() {
  vec2 safeSize = max(uSize, vec2(1.0));
  vec2 uv = FlutterFragCoord().xy / safeSize;
  float aspect = safeSize.x / safeSize.y;

  float t = uTime * 0.22 * uMotionScale;

  // 有機的な Kawarp スタイルの多点ドリフトグラデーション
  vec2 pA = vec2(0.26 + 0.18 * sin(t * 0.85), 0.28 + 0.16 * cos(t * 0.72));
  vec2 pB = vec2(0.74 + 0.15 * cos(t * 0.78), 0.44 + 0.18 * sin(t * 0.95));
  vec2 pC = vec2(0.46 + 0.18 * sin(t * 0.62 + 1.4), 0.80 + 0.12 * cos(t * 0.82));

  float wA = exp(-dot(uv - pA, uv - pA) * 3.1);
  float wB = exp(-dot(uv - pB, uv - pB) * 2.8);
  float wC = exp(-dot(uv - pC, uv - pC) * 3.0);
  float wSum = max(wA + wB + wC, 0.0001);

  vec3 meshColor = (uColorA * wA + uColorB * wB + uColorC * wC) / wSum;
  vec3 baseDark = mix(uColorA, uColorC, 0.5) * 0.34;
  vec3 finalColor = mix(baseDark, meshColor, clamp(wSum * 0.78, 0.25, 0.96));

  if (uTextureWeight > 0.001) {
    // アスペクト比を維持してアルバムアートを全画面カバーし、緩やかな Kawarp ワープを適用
    vec2 coverScale = aspect >= 1.0
        ? vec2(1.0, 1.0 / aspect)
        : vec2(aspect, 1.0);
    vec2 coverUv = (uv - 0.5) * coverScale / 1.18;
    vec2 rotated = rotate2d(coverUv, sin(t * 0.45) * 0.14) + 0.5;
    vec2 warp = vec2(
      sin(uv.y * 2.8 + t * 1.15) * 0.065 + cos(uv.x * 1.9 - t * 0.85) * 0.04,
      cos(uv.x * 2.5 - t * 1.05) * 0.065 + sin(uv.y * 2.1 + t * 0.90) * 0.04
    ) * uMotionScale;

    vec2 texUv = clamp(rotated + warp, 0.05, 0.95);
    vec3 texBlur;
    if (uTextureMix <= 0.0) {
      texBlur = sampleRichBlur(texUv, true);
    } else if (uTextureMix >= 1.0) {
      texBlur = sampleRichBlur(texUv, false);
    } else {
      texBlur = mix(
        sampleRichBlur(texUv, true),
        sampleRichBlur(texUv, false),
        uTextureMix
      );
    }
    // 暗転係数も重みに比例させ、フェード開始・終了で色が跳ばないようにする。
    vec3 base = mix(
      finalColor,
      finalColor * 0.85,
      clamp(uTextureWeight / 0.86, 0.0, 1.0)
    );
    finalColor = mix(base, texBlur, uTextureWeight);
  }

  // Dynamic Background 準拠の彩度ブースト (1.48x)
  float luma = dot(finalColor, vec3(0.2126, 0.7152, 0.0722));
  finalColor = clamp(mix(vec3(luma), finalColor, 1.48), 0.0, 1.0);

  // 明部自動減光（白飛び領域での白文字視認性保護、最大約 30% 減光）
  float postLuma = dot(finalColor, vec3(0.2126, 0.7152, 0.0722));
  float autoDim = mix(0.84, 0.56, smoothstep(0.45, 0.95, postLuma));
  finalColor *= autoDim;

  // 緩やかな周辺減光（中央・左右の奥行き演出）
  float distFromCenter = length(uv - vec2(0.46, 0.48));
  float vignette = smoothstep(1.35, 0.15, distFromCenter);
  finalColor *= mix(0.74, 1.0, vignette);

  // バンディング防止用の極微ディザリング
  float noise = fract(
    sin(dot(FlutterFragCoord().xy, vec2(12.9898, 78.233))) * 43758.5453
  );
  finalColor += (noise - 0.5) * 0.006;

  fragColor = vec4(clamp(finalColor, 0.0, 1.0) * uIntroAlpha, uIntroAlpha);
}
