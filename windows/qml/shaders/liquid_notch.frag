#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float totalW;
    float totalH;
    float padTop;
    float boxW;
    float boxH;
    float earR;
    float cornerR;
    float compactMode;
    float pureBlack;
    float dragHover;
    float specularX;
    float accentStrength;
    float floatingMode;
    vec4 accentColor;
} ubuf;

// Gradient-normalized p=2.6 superellipse (Apple G2 Continuous Squircle)
float squircleCorner(vec2 q, float r) {
    if (q.x > 0.0 && q.y > 0.0) {
        const float expP = 2.6;
        const float invP = 1.0 / 2.6;
        float xp = pow(q.x, expP);
        float yp = pow(q.y, expP);
        float s = xp + yp;
        float f = pow(s, invP) - r;
        vec2 grad = vec2(pow(q.x, expP - 1.0), pow(q.y, expP - 1.0)) * pow(s, invP - 1.0);
        return f / max(length(grad), 1e-4);
    }
    return max(q.x, q.y) - r;
}

// Dual-mode SDF:
// - floatingMode > 0.5: 4-corner Apple G2 Continuous Squircle Floating Dynamic Island (Droppy style)
// - floatingMode <= 0.5: Attached top-edge bezel notch with C1 concave ears + G2 squircle bottom corners
float notchSdf(vec2 p, float centerX, float halfW, float boxH, float F, float r, float floating) {
    float ax = abs(p.x - centerX);
    float py = p.y;
    float effH = max(4.0, boxH);

    if (floating > 0.5) {
        float rf = min(r, min(halfW, effH * 0.5));
        vec2 q = vec2(ax - (halfW - rf), abs(py - effH * 0.5) - (effH * 0.5 - rf));
        float pillness = smoothstep(effH * 0.36, effH * 0.48, rf);
        float dCirc = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - rf;
        return mix(squircleCorner(q, rf), dCirc, pillness);
    }

    if (F > 0.5 && (r + F) > effH) {
        vec2 cBot = vec2(halfW - r, boxH - r);
        float dyC = (r + F) - effH;
        float dxC = sqrt(max(0.0, (r + F) * (r + F) - dyC * dyC));
        vec2 cTop = vec2(cBot.x + dxC, F);
        float side = (ax - cBot.x) * (cTop.y - cBot.y) - (py - cBot.y) * (cTop.x - cBot.x);

        if (side <= 0.0) {
            if (ax <= cBot.x) return py - boxH;
            return length(vec2(ax, py) - cBot) - r;
        } else {
            if (ax >= cTop.x) return length(vec2(ax - cTop.x, max(py, 0.0)));
            return F - length(vec2(ax, py) - cTop);
        }
    } else {
        if (F > 0.5 && py < F) {
            float tipX = halfW + F;
            if (ax >= tipX) return length(vec2(ax - tipX, max(py, 0.0)));
            return F - length(vec2(ax - tipX, py - F));
        }
        vec2 q = vec2(ax - (halfW - r), py - (boxH - r));
        return squircleCorner(q, r);
    }
}

void main() {
    vec2 p = qt_TexCoord0 * vec2(ubuf.totalW, ubuf.totalH) - vec2(0.0, ubuf.padTop);
    float centerX = ubuf.totalW * 0.5;
    float cx = p.x - centerX;
    float halfW = ubuf.boxW * 0.5;
    float effH = max(4.0, ubuf.boxH);
    float F = min(ubuf.earR, halfW * 0.36);
    float r = min(ubuf.cornerR, min(halfW - 1.0, effH * 0.82));
    float flt = ubuf.floatingMode;

    float d0 = notchSdf(p, centerX, halfW, ubuf.boxH, F, r, flt);
    float openAmt = clamp(1.0 - ubuf.pureBlack * (1.0 - ubuf.dragHover), 0.0, 1.0);
    float shadowAmt = max(openAmt, flt * 0.65);

    // Feather-light macOS Droppy ambient elevation shadow
    float shadowA = 0.0;
    if (d0 > -1.0 && shadowAmt > 0.01) {
        float dShad = notchSdf(p - vec2(0.0, 2.5), centerX, halfW, ubuf.boxH, F, r, flt);
        float topMask = mix(smoothstep(0.0, 9.0, p.y), 1.0, flt);
        float tight = exp(-max(d0, 0.0) / 2.4) * 0.11;
        float wide = exp(-max(dShad, 0.0) / 7.5) * 0.09;
        float edgeCutoff = smoothstep(17.5, 2.0, max(d0, 0.0));
        shadowA = (tight + wide) * topMask * edgeCutoff * shadowAmt;
    }

    if (d0 > 1.6) {
        if (shadowA <= 0.001) {
            fragColor = vec4(0.0);
        } else {
            fragColor = vec4(0.0, 0.0, 0.0, shadowA) * ubuf.qt_Opacity;
        }
        return;
    }

    // Crisp 9-tap (3x3) rotated-grid SSAA in the edge band: razor-smooth premium Apple G2 squircle edges, fast at 165Hz
    float mask = 1.0;
    float hairline = 0.0;
    if (d0 > -2.4) {
        const float cs = 0.9615239;
        const float sn = 0.2747211;
        float covSum = 0.0;
        float rimSum = 0.0;
        for (int iy = -1; iy <= 1; ++iy) {
            float gy = float(iy) * 0.3333;
            for (int ix = -1; ix <= 1; ++ix) {
                float gx = float(ix) * 0.3333;
                vec2 off = vec2(gx * cs - gy * sn, gx * sn + gy * cs);
                float d = notchSdf(p + off, centerX, halfW, ubuf.boxH, F, r, flt);
                covSum += clamp(0.5 - d * 2.0, 0.0, 1.0);
                rimSum += smoothstep(-1.45, -1.05, d) * smoothstep(-0.30, -0.60, d);
            }
        }
        mask = covSum / 9.0;
        hairline = rimSum / 9.0;
    }

    float dither = (fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715)))) - 0.5) / 255.0;
    if (mask <= 0.001) {
        fragColor = vec4(0.0, 0.0, 0.0, shadowA) * ubuf.qt_Opacity;
        return;
    }

    // Closed pill: pure seamless OLED #000000 with feather-light Droppy ambient elevation shadow
    if (ubuf.pureBlack > 0.5 && ubuf.dragHover < 0.01) {
        float outA = mask + shadowA * (1.0 - mask);
        fragColor = vec4(0.0, 0.0, 0.0, outA) * ubuf.qt_Opacity;
        return;
    }

    float inside = max(-d0, 0.0);
    float vy = clamp(p.y / effH, 0.0, 1.0);
    float nx = clamp(cx / max(1.0, halfW), -1.0, 1.0);

    // Deep OLED dark + cover accent glow reaching past ~80% of the notch -> sleek dark smoked glass on the lower ~20%
    float vySmooth = smoothstep(mix(0.64, 0.68, ubuf.compactMode), 1.0, vy);
    float glassAmt = pow(vySmooth, 1.55);
    float maxClear = mix(0.31, 0.14, ubuf.compactMode);
    float bodyAlpha = clamp(0.99 - maxClear * glassAmt + dither, 0.68, 0.99);
    bodyAlpha = mix(bodyAlpha, 1.0, ubuf.pureBlack * (1.0 - ubuf.dragHover));

    vec3 oledBase = mix(vec3(0.004, 0.004, 0.007), vec3(0.014, 0.017, 0.024), glassAmt);
    float topGrad = pow(1.0 - smoothstep(0.0, 0.96, vy), 1.15);
    vec3 topAccentRgb = ubuf.accentColor.rgb * (0.34 * topGrad * ubuf.accentStrength * (1.0 - ubuf.compactMode));
    vec3 accentTintRgb = ubuf.accentColor.rgb * (0.045 * glassAmt * ubuf.accentStrength * (1.0 - ubuf.compactMode));
    vec3 baseRgb = mix(oledBase + topAccentRgb, vec3(0.08, 0.04, 0.14), ubuf.dragHover);

    // Premium whisper-thin Apple/Droppy optical bezel (clean, understated, zero loud grey wireframe)
    float topFade = mix(smoothstep(1.0, 12.0, p.y), 1.0, flt);
    float verticalCurve = mix(0.62, 1.0, smoothstep(0.35, 1.0, vy));
    float centerHighlight = 1.0 + 0.14 * (1.0 - abs(nx)) * smoothstep(0.75, 1.0, vy);

    float edgeRim = hairline * 0.115 * verticalCurve * centerHighlight * topFade;
    float dragRim = exp(-inside / 2.2) * 0.26 * ubuf.dragHover;

    vec3 rimCol = mix(vec3(0.86, 0.88, 0.94), clamp(ubuf.accentColor.rgb * 1.15, 0.0, 1.0), ubuf.accentStrength * 0.30 * (1.0 - ubuf.compactMode));
    vec3 bodyRgb = clamp(baseRgb + rimCol * edgeRim + accentTintRgb + vec3(0.84, 0.72, 1.0) * dragRim + dither, 0.0, 1.0);

    float effBodyA = clamp(bodyAlpha + edgeRim * 0.65 + dragRim * 0.45, 0.67, 1.0);
    float bodyCov = effBodyA * mask;
    float outAlpha = bodyCov + shadowA * (1.0 - bodyCov);
    vec3 premulRgb = bodyRgb * bodyCov;
    fragColor = vec4(premulRgb, outAlpha) * ubuf.qt_Opacity;
}
