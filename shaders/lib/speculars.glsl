vec3 schlick(vec3 N, vec3 V, vec3 F0) {
    float OneMinusCosTheta = 1 - clamp(dot(N, V), 0, 1);
    return F0 + (1 - F0) * pow4(OneMinusCosTheta) * OneMinusCosTheta;
}

// https://www.researchgate.net/publication/221546550_Fresnel_Term_Approximations_for_Metals
// vec3 fresnel_metals(vec3 N, vec3 V, mat2x3 Metal) {
//     vec3 n = Metal[0];
//     vec3 k = Metal[1];
//     float cosTheta = clamp(dot(N, V), 0, 1);
//     vec3 k2 = k * k;
//     vec3 A = pow2(n - 1) + 4 * n * pow(1 - cosTheta, 5) + k2;
//     vec3 B = pow2(n + 1) + k2;
//     return A / B;
// }
vec3 fresnel_metals(vec3 N, vec3 V, mat2x3 F) {
    const float thetaM = 1.425934;
    const float cosThetaM = cos(thetaM);

    const float cosThetaM5 = pow4(1 - cosThetaM) * (1 - cosThetaM);
    const float denom = 1 / (cosThetaM * cosThetaM5 * (1-cosThetaM));

    vec3 a = (F[0] + (1 - F[0]) * cosThetaM5 - F[1]) * denom;

    float cosTheta = clamp(dot(N, V), 0, 1);

    a = clamp(a, 0, 1);

    return F[0] + (1 - F[0]) * pow(1 - cosTheta, 5) - a * cosTheta * pow(1 - cosTheta, 6);
}

// https://www.guerrilla-games.com/read/decima-engine-advances-in-lighting-and-aa
float GetNoHSquared(float NoL, float NoV, float VoL) {
    const float SUN_RADIUS = 0.017;
    const float MOON_RADIUS = 0.02;

    const float SUN_RADIUS_TAN = tan(SUN_RADIUS);
    const float MOON_RADIUS_TAN = tan(MOON_RADIUS);
    const float SUN_RADIUS_COS = cos(SUN_RADIUS);
    const float MOON_RADIUS_COS = cos(MOON_RADIUS);

    float radiusTan = sunAngle < 0.5 ? SUN_RADIUS_TAN : MOON_RADIUS_TAN;
    float radiusCos = sunAngle < 0.5 ? SUN_RADIUS_COS : MOON_RADIUS_COS;
    
    // Early out if R falls within the disc
    float RoL = 2.0 * NoL * NoV - VoL;
    if (RoL >= radiusCos)
        return 1.0;

    float rOverLengthT = radiusCos * radiusTan * inversesqrt(1.0 - RoL * RoL);
    float NoTr = rOverLengthT * (NoV - RoL * NoL);
    float VoTr = rOverLengthT * (2.0 * NoV * NoV - 1.0 - RoL * VoL);

    // Calculate dot(cross(N, L), V). This could already be calculated and available.
    float triple = sqrt(saturate(1.0 - NoL * NoL - NoV * NoV - VoL * VoL + 2.0 * NoL * NoV * VoL));
    
    // Do one Newton iteration to improve the bent light vector
    float NoBr = rOverLengthT * triple, VoBr = rOverLengthT * (2.0 * triple * NoV);
    float NoLVTr = NoL * radiusCos + NoV + NoTr, VoLVTr = VoL * radiusCos + 1.0 + VoTr;
    float p = NoBr * VoLVTr, q = NoLVTr * VoLVTr, s = VoBr * NoLVTr;    
    float xNum = q * (-0.5 * p + 0.25 * VoBr * NoLVTr);
    float xDenom = p * p + s * ((s - 2.0 * p)) + NoLVTr * ((NoL * radiusCos + NoV) * VoLVTr * VoLVTr + 
                   q * (-0.5 * (VoLVTr + VoL * radiusCos) - 0.5));
    float twoX1 = 2.0 * xNum / (xDenom * xDenom + xNum * xNum);
    float sinTheta = twoX1 * xDenom;
    float cosTheta = 1.0 - twoX1 * xNum;
    NoTr = cosTheta * NoTr + sinTheta * NoBr; // use new T to update NoTr
    VoTr = cosTheta * VoTr + sinTheta * VoBr; // use new T to update VoTr
    
    // Calculate (N.H)^2 based on the bent light vector
    float newNoL = NoL * radiusCos + NoTr;
    float newVoL = VoL * radiusCos + VoTr;
    float NoH = NoV + newNoL;
    float HoH = 2.0 * newVoL + 2.0;
    return max(0.0, NoH * NoH / HoH);
}


float DistributionGGX(vec3 N, vec3 H, vec3 V, float roughness) {
    float a = roughness * roughness;
    float a2 = a * a;
    float NdotH2 = GetNoHSquared(dot(N, sLightPosN), dot(V, N), dot(V, sLightPosN));

    float num = a2;
    float denom = (NdotH2 * (a2 - 1.0) + 1.0);
    denom = PI * denom * denom;

    return num / denom;
}

float GeometrySchlickGGX(float NdotV, float roughness) {
    float r = (roughness + 1.0);
    float k = (r * r) / 8.0;

    float num = NdotV;
    float denom = NdotV * (1.0 - k) + k;

    return num / denom;
}
float GeometrySmith(vec3 N, vec3 V, vec3 L, float roughness) {
    float NdotV = max(dot(N, V), 0.0);
    float NdotL = max(dot(N, L), 0.0);
    float ggx2 = GeometrySchlickGGX(NdotV, roughness);
    float ggx1 = GeometrySchlickGGX(NdotL, roughness);

    return ggx1 * ggx2;
}

vec3 cook_torrance(vec3 V, vec3 LightDir, vec3 Normal, float Roughness, vec3 H, vec3 F) {
    float D = DistributionGGX(Normal, H, V, Roughness);
    float G = GeometrySmith(Normal, V, LightDir, Roughness);
    vec3 Final = (D * F * G) / (4 * max(dot(V, Normal), 0) * max(dot(Normal, LightDir), 0) + 0.001);
    return min(Final, vec3(50));
}
