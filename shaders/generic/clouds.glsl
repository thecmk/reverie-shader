const float DENSITY = 2.0;

const float CLOUD_EXTINCTION = 0.5;
const float CLOUD_SCATTERING = CLOUD_EXTINCTION;

// Multiple scattering approximation constants
const float a_BASE = 0.4; // attenuation 
const float b_BASE = 0.5; // contribution
const float c_BASE = 0.6; // eccentricity attenuation
const int MULTIPLE_SCATTERING_ORDERS = 4;

void intersect_with_cloud_plane_light(vec3 WorldPos, inout vec3 EndPos, vec3 RayDir) {
    if (RayDir.y > 0) {
        EndPos = intersectRayWithPlane(WorldPos, RayDir, CLOUD_UPPER_PLANE);
    }
    else {
        EndPos = intersectRayWithPlane(WorldPos, RayDir, CLOUD_LOWER_PLANE);
    }
}

float[MULTIPLE_SCATTERING_ORDERS] calc_mie_phase(float VdotL) {
    float[MULTIPLE_SCATTERING_ORDERS] MiePhase;
    float g = 1;

    for(int i = 0; i < MULTIPLE_SCATTERING_ORDERS; i++) {
        MiePhase[i] = hg_draine(VdotL, g);

        g *= c_BASE;
    }
    
    return MiePhase;
}

struct LightData {
    float MiePhaseSun[MULTIPLE_SCATTERING_ORDERS], MiePhaseMoon[MULTIPLE_SCATTERING_ORDERS];
    bool MarchToSun, MarchToMoon;
};

float get_optical_depth_volumetric(vec3 LightPosN, vec3 WorldPosC, float Dither, bool CheapTrace, int SampleCount) {
    float OpticalDepth = 0;
    vec3 EndPosL;
    intersect_with_cloud_plane_light(WorldPosC, EndPosL, LightPosN);
    float StepSizeL = min(32, length(EndPosL) / SampleCount);
    vec3 StepL = LightPosN * StepSizeL;
    vec3 WorldPosCL = WorldPosC + StepL * 0.5;
    for (int i = 1; i <= SampleCount; i++) {
        float DensityL = 0;
        if(CheapTrace) {
            DensityL = max(0, noise_clouds_base(WorldPosCL) - 0.06);
        } else {
            DensityL = noise_clouds(WorldPosCL);
        }
        DensityL *= DENSITY;
        OpticalDepth += DensityL;

        WorldPosCL += StepL;
    }


    return OpticalDepth * StepSizeL * CLOUD_EXTINCTION;
}

float march_to_light_volumetric(vec3 LightPosN, vec3 WorldPosC, float Dither, float[MULTIPLE_SCATTERING_ORDERS] MiePhase, bool CheapTrace) {
    float OpticalDepth = get_optical_depth_volumetric(LightPosN, WorldPosC, Dither, CheapTrace, 4);
    float L = 0;
    float a = 1;
    float b = 1;

    for(int i = 0; i < MULTIPLE_SCATTERING_ORDERS; i++) {
        L += b * MiePhase[i] * exp(-a * OpticalDepth) * exp(-a * 2 * OpticalDepth) * 2;

        a *= a_BASE;
        b *= b_BASE;
    }

    return L * CLOUD_SCATTERING;
}

vec4 get_clouds_volumetric(vec3 PlayerPos, vec3 PlayerPosN, const int STEP_COUNT, vec3 CameraPos, vec3 SunDir, vec2 Dither, LightData Ld, float Depth, inout float DistToCloud) {
    vec3 StartPos, EndPos;
    bool Hit = intersect_with_cloud_plane(CameraPos, StartPos, EndPos, PlayerPosN, CLOUD_LOWER_PLANE, CLOUD_UPPER_PLANE);
    if (!Hit) return vec4(vec3(0), 1);

    // Calculate intersection with terrain
    float DistToCloudPlaneStart = len2(StartPos);
    if(Depth < 1) {
        float DistToTerrain = len2(PlayerPos);
        float DistToCloudPlaneEnd = len2(EndPos);
        if(DistToCloudPlaneStart > DistToTerrain) return vec4(vec3(0), 1);
        if(DistToCloudPlaneEnd > DistToTerrain) EndPos = PlayerPos;
    }

    float StepCount = adaptive_samples(STEP_COUNT, PlayerPosN.y);

    vec3 Step = (EndPos - StartPos) / StepCount;
    float StepSize = length(Step);
    float TotalTransmittance = 1;
    vec3 TotalScattering = vec3(0);

    int totalSteps = 0;

    int MissCount = 1;
    int StepInterval = 4; // Use a cheap trace when we hit nothing, then switch to a more expensive trace after we hit something.
    for (int i = StepInterval; i <= StepCount; i += StepInterval, totalSteps++) {
        vec3 PlayerPosC = StartPos + (Dither.x + i) * Step;
        vec3 WorldPosC = PlayerPosC + CameraPos;

        float Density = 0;
        if(MissCount >= 1) {
            Density = max(0, noise_clouds_base(WorldPosC) - 0.01);
        } else {
            Density = noise_clouds(WorldPosC);
        }
        if (Density <= 1e-4) {
            MissCount++;
            if(MissCount > 1) {
                StepInterval = 4;
            }
            continue;
        }

        // Switch to expensive trace after we hit something
        if(MissCount > 0) {
            i -= StepInterval;
            StepInterval = 1;
            MissCount = 0;
            continue;
        }

        if(DistToCloud >= 1e8) {
            DistToCloud = length(PlayerPosC);
        }

        Density *= DENSITY;

        float Transmittance = exp(-Density * StepSize * CLOUD_EXTINCTION);
        
        float AmbientFactor = linstep(CLOUD_LOWER_PLANE, CLOUD_UPPER_PLANE, WorldPosC.y);
        vec3 Scattering = dataBuf.AmbientColor * ISOTROPIC_PHASE * 10 * AmbientFactor;

        bool DoCheapLightTrace = TotalTransmittance < 0.3;    
        if (Ld.MarchToSun) {
            Scattering += dataBuf.SunColorVlClouds * march_to_light_volumetric(SunDir, WorldPosC, Dither.y, Ld.MiePhaseSun, DoCheapLightTrace);
        }
        if (Ld.MarchToMoon) {
            Scattering += dataBuf.MoonColorVlClouds * march_to_light_volumetric(-SunDir, WorldPosC, Dither.y, Ld.MiePhaseMoon, DoCheapLightTrace);
        }

        if(lightningBoltPosition.w > 0) {
            float VdotLi = distance(lightningBoltPosition.xz, PlayerPosC.xz) * 0.07;
            Scattering += vec3(10) * ISOTROPIC_PHASE * exp(-VdotLi);
        }
        
        Scattering *= TotalTransmittance * (1 - Transmittance) / CLOUD_EXTINCTION;

        TotalScattering += Scattering;
        TotalTransmittance *= Transmittance;

        if(TotalTransmittance <= 1e-3) break;
    }

    if(StartPos == vec3(0) && DistToCloud < 32) { // If the player is inside a cloud
        DistToCloud = 0;
    }

    vec4 Final = vec4(TotalScattering, TotalTransmittance);
    return Final;
}

float get_optical_depth_flat(vec3 LightPosN, vec3 CloudPos, float Dither, int SampleCount) {
    float OpticalDepth = 0;
    float StepSizeL = 64;
    vec3 StepL = LightPosN * StepSizeL;
    StepL.y = 0;
    vec3 CloudPosCL = CloudPos + StepL * Dither;
    for (int i = 1; i <= SampleCount; i++) {
        float DensityL = noise_clouds_flat(CloudPosCL);
        OpticalDepth += DensityL;

        CloudPosCL += StepL;
    }
    return OpticalDepth * StepSizeL * CLOUD_EXTINCTION;
}

float march_to_light_flat(vec3 LightPosN, vec3 CloudPos, float Dither, float[MULTIPLE_SCATTERING_ORDERS] MiePhase) {
    float OpticalDepth = get_optical_depth_flat(LightPosN, CloudPos, Dither, 4);
    float L = 0;
    float a = 1;
    float b = 1;

    for(int i = 0; i < MULTIPLE_SCATTERING_ORDERS; i++) {
        L += b * MiePhase[i] * exp(-a * OpticalDepth);

        a *= a_BASE;
        b *= b_BASE;
    }

    return L * CLOUD_SCATTERING;
}

vec4 get_clouds_flat(vec3 PlayerPos, vec3 PlayerPosN, vec3 CameraPos, vec3 SunDir, vec2 Dither, LightData Ld, float Depth, inout float DistToCloud) {
    vec3 CloudPos = intersectRayWithPlane(CameraPos, PlayerPosN, 500);
    if (CloudPos == vec3(0)) return vec4(vec3(0), 1);
    if(Depth < 1) {
        float DistToTerrain = len2(PlayerPos);
        if(DistToTerrain < len2(CloudPos)) return vec4(vec3(0), 1);
    }
    CloudPos += CameraPos;

    float Density = noise_clouds_flat(CloudPos);
    if (Density <= 1e-5) {
        return vec4(0, 0, 0, 1);
    }
    DistToCloud = length(CloudPos - CameraPos);
    Density *= DENSITY;

    float Transmittance = exp(-Density * 50 * CLOUD_EXTINCTION);
    vec3 Scattering = dataBuf.AmbientColor * ISOTROPIC_PHASE * 5;
    if (Ld.MarchToSun) {
        Scattering += dataBuf.SunColorFlatClouds * march_to_light_flat(SunDir, CloudPos, Dither.x, Ld.MiePhaseSun);
    }
    if (Ld.MarchToMoon) {
        Scattering += dataBuf.MoonColorFlatClouds * march_to_light_flat(-SunDir, CloudPos, Dither.x, Ld.MiePhaseMoon);
    }

    Scattering *= (1 - Transmittance) / CLOUD_EXTINCTION;

    vec4 Final = vec4(Scattering, Transmittance);
    return Final;
}


vec4 get_clouds(vec3 PlayerPos, vec3 PlayerPosN, const int STEP_COUNT, vec3 CameraPos, const bool AnimateNoise, vec2 FragCoord, float Depth, inout float DistToCloud) {
    vec2 Dither = blue_noise(FragCoord, AnimateNoise).rg;
    
    float LHeight = sin(sunAngle * TAU);
    LightData Ld;
    Ld.MarchToSun = LHeight > -0.1;
    Ld.MarchToMoon = LHeight < 0.1;

    vec3 SunDir = view_player(sunPosN, false);
    if (Ld.MarchToSun) {
        float VdotL = dot(SunDir, PlayerPosN);
        Ld.MiePhaseSun = calc_mie_phase(VdotL);
    }
    if (Ld.MarchToMoon) {
        float VdotL = dot(-SunDir, PlayerPosN);
        Ld.MiePhaseMoon = calc_mie_phase(VdotL);
    }


    float _DistToCloudVol = DistToCloud;
    vec4 CloudData = get_clouds_volumetric(PlayerPos, PlayerPosN, STEP_COUNT, CameraPos, SunDir, Dither, Ld, Depth, _DistToCloudVol);

    if(CloudData.a > 0.01) {
        float _DistToCloudFlat = DistToCloud;
        vec4 CloudDataFlat = get_clouds_flat(PlayerPos, PlayerPosN, CameraPos, SunDir, Dither, Ld, Depth, _DistToCloudFlat);
        DistToCloud = min(_DistToCloudFlat, _DistToCloudVol); // Return dist to nearest cloud

        // Apply volumetric clouds on top of flat clouds, then use the new values
        CloudDataFlat *= CloudData.a;
        CloudDataFlat.rgb += CloudData.rgb;
        CloudData = CloudDataFlat;
    } else {
        DistToCloud = _DistToCloudVol;
    }

    float FogFactor = max(0, DistToCloud - 1000) / 10000; 
    FogFactor = exp(-3 * FogFactor);
    return mix(vec4(0, 0, 0, 1), CloudData, FogFactor);
}