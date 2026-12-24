#version 460 core
// Colours a photo for MarzNet Studio. The preview and the shared photo are both
// drawn with this, so they always match. lib/studio/photo_painter.dart feeds it.
#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;     // The photo's size in the units it is drawn in.
uniform vec4 uRed;      // How each new colour mixes the old ones, plus an amount.
uniform vec4 uGreen;
uniform vec4 uBlue;
uniform vec4 uLight;    // Highlights, shadows, sharpness and the sharpening step.
uniform sampler2D uPhoto;

out vec4 fragColor;

vec3 look(vec2 at) {
  return texture(uPhoto, clamp(at, vec2(0.0), vec2(1.0))).rgb;
}

void main() {
  vec2 at = FlutterFragCoord().xy / uSize;
  vec4 photo = texture(uPhoto, at);
  vec3 colour = photo.rgb;

  if (uLight.z > 0.0) {
    vec2 near = vec2(uLight.w) / uSize;
    vec3 around = look(at + vec2(near.x, 0.0)) + look(at - vec2(near.x, 0.0)) +
                  look(at + vec2(0.0, near.y)) + look(at - vec2(0.0, near.y));
    colour = clamp(colour + (colour * 4.0 - around) * uLight.z * 0.45, 0.0, 1.0);
  }

  vec4 mixed = vec4(colour, 1.0);
  colour = clamp(vec3(dot(uRed, mixed), dot(uGreen, mixed), dot(uBlue, mixed)), 0.0, 1.0);

  float light = dot(colour, vec3(0.2126, 0.7152, 0.0722));
  float high = smoothstep(0.4, 1.0, light) * uLight.x * 0.45;
  colour += high > 0.0 ? (1.0 - colour) * high : colour * high;
  float low = (1.0 - smoothstep(0.0, 0.6, light)) * uLight.y * 0.45;
  colour += low > 0.0 ? (1.0 - colour) * low * 0.7 : colour * low;

  fragColor = vec4(clamp(colour, 0.0, 1.0) * photo.a, photo.a);
}
