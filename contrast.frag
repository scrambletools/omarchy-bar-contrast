#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 themeText;
    vec4 themeContrast;
    vec4 fillColor;
    vec4 mistColor;
    vec4 wallpaperRect;
    vec2 wallpaperTexel;
    float threshold;
    float mistCoverage;
    float blurRadius;
};

layout(binding = 1) uniform sampler2D barContrastSource;
layout(binding = 2) uniform sampler2D wallpaper;

vec3 toLinear(vec3 srgb) {
    return mix(srgb / 12.92, pow((srgb + 0.055) / 1.055, vec3(2.4)), step(0.04045, srgb));
}

vec3 toSrgb(vec3 linear) {
    return mix(linear * 12.92, 1.055 * pow(linear, vec3(1.0 / 2.4)) - 0.055, step(0.0031308, linear));
}

float luminance(vec3 srgb) {
    return dot(toLinear(srgb), vec3(0.2126, 0.7152, 0.0722));
}

float contrastRatio(float first, float second) {
    return (max(first, second) + 0.05) / (min(first, second) + 0.05);
}

vec3 backdropAt(vec2 uv) {
    vec2 wallpaperUv = wallpaperRect.xy + uv * wallpaperRect.zw;
    vec2 spread = wallpaperTexel * blurRadius;
    vec3 sum = vec3(0.0);
    for (int row = -1; row <= 1; ++row) {
        for (int column = -1; column <= 1; ++column) {
            sum += texture(wallpaper, wallpaperUv + vec2(float(column), float(row)) * spread).rgb;
        }
    }
    vec3 backdrop = mix(sum / 9.0, mistColor.rgb, mistCoverage);
    return backdrop * (1.0 - fillColor.a) + fillColor.rgb;
}

void main() {
    vec4 texel = texture(barContrastSource, qt_TexCoord0);
    if (texel.a < 0.004) {
        fragColor = texel * qt_Opacity;
        return;
    }

    vec3 color = texel.rgb / texel.a;
    float backdropLuminance = luminance(backdropAt(qt_TexCoord0));
    float colorLuminance = luminance(color);
    float ownRatio = contrastRatio(colorLuminance, backdropLuminance);

    float textLuminance = luminance(themeText.rgb);
    float contrastLuminance = luminance(themeContrast.rgb);
    float textRatio = contrastRatio(textLuminance, backdropLuminance);
    float contrastRatioValue = contrastRatio(contrastLuminance, backdropLuminance);
    bool goDarker = (textRatio >= contrastRatioValue ? textLuminance : contrastLuminance) < backdropLuminance;
    vec3 themeAlternative = textRatio >= contrastRatioValue ? themeText.rgb : themeContrast.rgb;

    // Corrected pixels aim for at least 3:1 even when the threshold is set lower.
    float target = max(threshold, 3.0);

    // Colored pixels keep their hue and move only as far in luminance as the target ratio needs.
    vec3 colorLinear = toLinear(color);
    float targetLuminance = goDarker
        ? min(colorLuminance, max((backdropLuminance + 0.05) / target - 0.05, 0.0))
        : max(colorLuminance, min(target * (backdropLuminance + 0.05) - 0.05, 1.0));
    vec3 shiftedLinear = goDarker
        ? colorLinear * (targetLuminance / max(colorLuminance, 1e-4))
        : 1.0 - (1.0 - colorLinear) * ((1.0 - targetLuminance) / max(1.0 - colorLuminance, 1e-4));
    float brightest = max(color.r, max(color.g, color.b));
    float saturation = (brightest - min(color.r, min(color.g, color.b))) / max(brightest, 1e-4);
    vec3 alternative = mix(themeAlternative, toSrgb(clamp(shiftedLinear, 0.0, 1.0)), smoothstep(0.2, 0.45, saturation));

    float alternativeRatio = contrastRatio(luminance(alternative), backdropLuminance);
    float flip = (1.0 - smoothstep(threshold * 0.95, threshold, ownRatio))
        * smoothstep(1.2, 1.5, alternativeRatio / ownRatio);
    fragColor = vec4(mix(color, alternative, flip) * texel.a, texel.a) * qt_Opacity;
}
