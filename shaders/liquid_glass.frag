#version 320 es
precision highp float;

#include <flutter/runtime_effect.glsl>

// Slot 0..1: Impeller 自动填入整帧 backdrop 纹理的物理像素尺寸。
uniform vec2 u_size;
// Sampler 0: Impeller 自动绑定 backdrop 纹理。
uniform sampler2D u_backdrop;

// Slot 2..5: 当前液态玻璃组件在 backdrop 坐标系下的实时物理矩形 (left, top, width, height)。
uniform float u_rect_x;
uniform float u_rect_y;
uniform float u_rect_w;
uniform float u_rect_h;

// Slot 6: 胶囊/圆角物理半径（像素）。
uniform float u_radius;
// Slot 7: 边缘光学曲率带物理宽度（像素）。
uniform float u_bevel;
// Slot 8: 外沿最大凸透镜折射位移（像素）。
uniform float u_lens_scale;
// Slot 9: 单遍柔焦半径（物理像素）。
uniform float u_blur_px;
// Slot 10: 透底色彩提饱和倍率（如 1.70）。
uniform float u_saturation;
// Slot 11: 边缘微妙色散偏移量（物理像素）。
uniform float u_dispersion;

out vec4 frag_color;

vec2 safeSampleUv(vec2 pos, vec2 texSize) {
  return clamp(pos, vec2(0.5), texSize - vec2(0.5)) / texSize;
}

void main() {
  vec2 texSize = max(u_size, vec2(1.0));
  vec2 fragPos = FlutterFragCoord().xy;

  vec2 rectSize = max(vec2(u_rect_w, u_rect_h), vec2(1.0));
  vec2 halfSize = rectSize * 0.5;
  vec2 center = vec2(u_rect_x, u_rect_y) + halfSize;
  float radius = min(u_radius, min(halfSize.x, halfSize.y));

  // Capsule / RRect 有向距离场（与原型 buildLiquidLensMap 数学同源）。
  vec2 p = fragPos - center;
  vec2 innerHalf = max(halfSize - vec2(radius), vec2(0.0));
  vec2 q = clamp(p, -innerHalf, innerHalf);
  vec2 d = p - q;
  float distToCore = length(d);
  float distFromEdge = max(0.0, radius - distToCore);
  float bevel = min(u_bevel, radius);

  vec2 samplePos = fragPos;
  vec2 normal = vec2(0.0);
  float lensCurve = 0.0;

  if (bevel > 0.001 && distFromEdge < bevel && distToCore > 0.001) {
    float t = clamp(1.0 - distFromEdge / bevel, 0.0, 1.0);
    // 凸透镜边缘剖面：越近外沿曲率越陡。
    lensCurve = pow(t, 1.85);
    normal = d / distToCore;
    // 与原型 SVG feDisplacementMap (scale * 118/255 ≈ 0.463) 对齐。
    samplePos = fragPos + normal * (lensCurve * u_lens_scale * 0.463);
  }

  // 单遍 9-tap 圆盘柔焦（无额外离屏快照，保持 1 pass 渲染与准确屏幕坐标）。
  vec4 color;
  if (u_blur_px > 0.05) {
    float r1 = u_blur_px * 0.85;
    float r2 = u_blur_px * 0.884;
    color = texture(u_backdrop, safeSampleUv(samplePos, texSize)) * 0.24;
    color += texture(u_backdrop, safeSampleUv(samplePos + vec2(r1, 0.0), texSize)) * 0.11;
    color += texture(u_backdrop, safeSampleUv(samplePos + vec2(-r1, 0.0), texSize)) * 0.11;
    color += texture(u_backdrop, safeSampleUv(samplePos + vec2(0.0, r1), texSize)) * 0.11;
    color += texture(u_backdrop, safeSampleUv(samplePos + vec2(0.0, -r1), texSize)) * 0.11;
    color += texture(u_backdrop, safeSampleUv(samplePos + vec2(r2, r2), texSize)) * 0.08;
    color += texture(u_backdrop, safeSampleUv(samplePos + vec2(-r2, r2), texSize)) * 0.08;
    color += texture(u_backdrop, safeSampleUv(samplePos + vec2(r2, -r2), texSize)) * 0.08;
    color += texture(u_backdrop, safeSampleUv(samplePos + vec2(-r2, -r2), texSize)) * 0.08;
  } else {
    color = texture(u_backdrop, safeSampleUv(samplePos, texSize));
  }

  // 仅在曲率带边缘施加极轻微棱镜色散，正文区零色散。
  if (u_dispersion > 0.01 && lensCurve > 0.05) {
    vec2 dispOffset = normal * (lensCurve * u_dispersion);
    float redShift = texture(u_backdrop, safeSampleUv(samplePos + dispOffset, texSize)).r;
    float blueShift = texture(u_backdrop, safeSampleUv(samplePos - dispOffset, texSize)).b;
    color.r = mix(color.r, redShift, 0.35 * lensCurve);
    color.b = mix(color.b, blueShift, 0.35 * lensCurve);
  }

  // Rec.709 亮度保持提饱和（按预乘 Alpha 安全解算并回乘 color.a，确保 rgb <= a）。
  float alpha = max(color.a, 0.0001);
  vec3 rgb = color.rgb / alpha;
  float luma = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
  rgb = clamp(mix(vec3(luma), rgb, u_saturation), 0.0, 1.0);
  frag_color = vec4(rgb * color.a, color.a);
}
