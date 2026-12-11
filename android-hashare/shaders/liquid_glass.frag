#version 460 core
#include <flutter/runtime_effect.glsl>

// Engine-populated uniforms required by Flutter ImageFilter.shader
uniform vec2 u_size;
uniform sampler2D u_texture;

// Custom optical parameters (in physical pixels / normalized scalars)
uniform float u_radius;      // Corner radius (px)
uniform float u_bevel;       // Optical curved rim width (px)
uniform float u_refract;     // Edge lens refraction displacement (px)
uniform float u_dispersion;  // RGB chromatic aberration factor (0.0 .. 0.4)
uniform float u_saturation;  // Vibrancy / saturation boost (1.0 .. 1.6)
uniform float u_is_dark;     // 1.0 for dark theme, 0.0 for light theme
uniform float u_ultra;       // 1.0 for crystal-clear Ultra mode, 0.0 for Standard
uniform vec4 u_tint;         // Glass body tint RGBA

out vec4 fragColor;

vec2 sampleUv(vec2 uv) {
    vec2 c = clamp(uv, vec2(0.002), vec2(0.998));
#ifdef IMPELLER_TARGET_OPENGLES
    c.y = 1.0 - c.y;
#endif
    return c;
}

void main() {
    vec2 safeSize = max(u_size, vec2(1.0));
    vec2 fragPos = FlutterFragCoord().xy;
    vec2 uv = fragPos / safeSize;

    // Rounded-rectangle signed distance field in physical pixel coordinates
    vec2 halfSize = safeSize * 0.5;
    vec2 p = fragPos - halfSize;
    float r = clamp(u_radius, 0.0, min(halfSize.x, halfSize.y));
    vec2 innerHalf = max(halfSize - vec2(r), vec2(0.0));
    vec2 q = abs(p) - innerHalf;
    float sd = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - r;

    // Distance inward from the rounded glass boundary
    float edgeDist = max(-sd, 0.0);
    float bevel = clamp(u_bevel, 4.0, min(halfSize.x, halfSize.y) * 0.48);

    // Outward 2D surface normal of the rounded rectangle
    vec2 signP = vec2(p.x < 0.0 ? -1.0 : 1.0, p.y < 0.0 ? -1.0 : 1.0);
    vec2 grad;
    if (q.x > 0.0 && q.y > 0.0) {
        grad = normalize(max(q, vec2(0.0)) * signP);
    } else if (q.x > q.y) {
        grad = vec2(signP.x, 0.0);
    } else {
        grad = vec2(0.0, signP.y);
    }

    // Smooth convex glass lens profile near the perimeter (0 in center -> 1 at rim)
    float t = clamp(1.0 - edgeDist / bevel, 0.0, 1.0);
    float lens = t * t * (3.0 - 2.0 * t);
    float rimBend = mix(lens, pow(t, 2.2), 0.55);

    // Optical refraction displacement (bends backdrop inward through curved glass edge)
    vec2 disp = -grad * (rimBend * u_refract) / safeSize;

    // Subtle RGB chromatic dispersion along the curved bevel
    float dispScale = u_dispersion * rimBend;
    vec4 rSample = texture(u_texture, sampleUv(uv + disp * (1.0 + dispScale)));
    vec4 gSample = texture(u_texture, sampleUv(uv + disp));
    vec4 bSample = texture(u_texture, sampleUv(uv + disp * (1.0 - dispScale)));
    float sampleAlpha = clamp((rSample.a + gSample.a + bSample.a) / 3.0, 0.0, 1.0);
    vec3 fallbackBg = mix(vec3(0.92, 0.95, 1.0), vec3(0.08, 0.13, 0.24), u_is_dark);
    vec3 sampledColor = vec3(rSample.r, gSample.g, bSample.b);
    vec3 color = mix(fallbackBg, sampledColor, sampleAlpha);

    // Apple / FlClash vibrancy (optical saturation boost)
    float luma = dot(color, vec3(0.2126, 0.7152, 0.0722));
    color = mix(vec3(luma), color, u_saturation);

    // Subtle brightening lift inside the glass body (never darken dark mode into black slab)
    float lift = mix(0.03, 0.025, u_is_dark) * mix(1.0, 0.7, u_ultra);
    color = clamp(color + vec3(lift), 0.0, 1.0);

    // Blend subtle translucent glass body tint (very low alpha so optics shine through)
    color = mix(color, u_tint.rgb, u_tint.a);

    // Directional Fresnel specular highlight along top-left & bottom-right glass bevels
    vec2 lightDir = normalize(vec2(-0.70, -0.71));
    float facing = dot(grad, lightDir);
    float topLeftSpec = pow(max(facing, 0.0), 1.65);
    float bottomRightSpec = pow(max(-facing, 0.0), 2.35) * 0.52;
    float specular = topLeftSpec + bottomRightSpec;

    // Crisp outer rim hairline + soft inner caustic glow
    float hairlinePx = max(2.2, bevel * 0.14);
    float outerRim = smoothstep(hairlinePx, 0.0, edgeDist);
    float innerCaustic = smoothstep(bevel * 0.85, 0.0, edgeDist) * (1.0 - outerRim * 0.5);

    float rimStrength = mix(
        mix(0.58, 0.82, u_ultra),
        mix(0.32, 0.48, u_ultra),
        u_is_dark
    );
    float causticStrength = mix(
        mix(0.14, 0.22, u_ultra),
        mix(0.07, 0.12, u_ultra),
        u_is_dark
    );

    vec3 specColor = mix(vec3(1.0), vec3(0.86, 0.93, 1.0), u_is_dark);
    color += specColor * (outerRim * (0.20 + specular * 0.85) * rimStrength);
    color += specColor * (innerCaustic * (0.25 + specular * 0.75) * causticStrength);

    // Subtle dark micro-edge contrast on light mode so crystal glass separates cleanly
    float outerShade = smoothstep(hairlinePx * 0.65, 0.0, edgeDist) * (1.0 - max(facing, 0.0));
    color -= vec3(outerShade * mix(0.035, 0.0, u_is_dark));

    fragColor = vec4(clamp(color, 0.0, 1.0), 1.0);
}
