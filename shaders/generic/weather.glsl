vec4 get_seasons_color(vec4 glcolor) {
    if(glcolor.rgb != vec3(1)) {
            glcolor.rgb = rgb_to_hsv(glcolor.rgb);

            const_not_rt vec3 Spring = vec3(SPRING_HUE, SPRING_SAT, SPRING_VAL);
            const_not_rt vec3 Summer = vec3(SUMMER_HUE, SUMMER_SAT, SUMMER_VAL);
            const_not_rt vec3 Autumn = vec3(AUTUMN_HUE, AUTUMN_SAT, AUTUMN_VAL);
            const_not_rt vec3 Winter = vec3(WINTER_HUE, WINTER_SAT, WINTER_VAL);

            // Blend between seasons
            float TimeOfYear = worldDay % 120;
            float SpringS = clamp(TimeOfYear,0,30) / 30;
            float SummerS = clamp(TimeOfYear-30,0,30) / 30;
            float AutumnS = clamp(TimeOfYear-60,0,30) / 30;
            float WinterS = clamp(TimeOfYear-90,0,30) / 30;
            vec3 TintMixed = mix(mix(mix(mix(Spring, Summer, SpringS), Autumn, SummerS), Winter, AutumnS), Spring, WinterS);

            #ifdef SEASONS_TEMPERATE_BIOME_CHECK
                float IsBiomeTemperate = glcolor.r < 0.3 ? smoothstep(0.15, 0.3, glcolor.r) : 1-smoothstep(0.3, 0.35, glcolor.r);
                TintMixed *= IsBiomeTemperate;
            #endif

            glcolor.rgb += TintMixed;
                
            glcolor.rgb = hsv_to_rgb(glcolor.rgb);
        }
    return glcolor;
}

vec3 get_wavy_plants(vec3 WorldPos, float Id, bool IsBelowMid) {
    #ifndef WAVE_LEAVES
        if(Id == MATERIAL_LEAVES)
            return WorldPos;
    #endif

    vec3 WavePos = (WorldPos / WAVE_SIZE + frameTimeCounter * (WAVE_SPEED + thunderStrength) * vec3(windDirection.x, 1, windDirection.y));
    WavePos = sin(WavePos);
    float Noise = WavePos.x * WavePos.y * WavePos.z;
    vec3 Wind = vec3(windDirection.x, 0.5, windDirection.y) * mix(vec3(Noise), WavePos, 0.5) * (WAVE_AMPLITUDE + thunderStrength * 0.1);



    if(Id == MATERIAL_SHORT_PLANT) {
        if(IsBelowMid)
            WorldPos += Wind;
    }
    else if(Id == MATERIAL_TALL_PLANT_LOWER) {
        if(IsBelowMid)
            WorldPos += Wind / 2;
    }
    else if(Id == MATERIAL_TALL_PLANT_UPPER) {
        if(!IsBelowMid)
            WorldPos += Wind / 2;
        else
            WorldPos += Wind;
    }
    else {
        WorldPos += Wind;
    }
    return WorldPos;
}

vec2 change_dir(vec3 Coords, vec3 WorldNormal) {
    if(abs(WorldNormal.y) < 0.01) {
        if(abs(WorldNormal.x) < 0.5) {
            Coords.xz = Coords.xy * sign(-WorldNormal.z);
        } else {
            Coords.xz = Coords.yz * sign(-WorldNormal.x);
        }
    }
    return Coords.xz;
}

MaterialProperties shader_snow(MaterialProperties Mat, Positions Pos, mat3 TBN, float Ao, bool IsDH) {
    if(snowStrength < 0.01) return Mat;
    if(Mat.Id >= MATERIAL_SSS_WEAK && Mat.Id <= MATERIAL_TALL_PLANT_UPPER || Mat.Id > MATERIAL_FLOODFILL_PASSTHROUGH) return Mat;

    // We need player feet pos here
    mat4 m = IsDH ? vxModelViewInv : gbufferModelViewInverse;
    Pos.Player += m[3].xyz;
    Pos.World = Pos.Player + cameraPosition;
    #ifdef WAVY_PLANTS
        if(Mat.Id == MATERIAL_LEAVES || Mat.Id == MATERIAL_SHORT_PLANT) {
            Pos.World -= (get_wavy_plants(Pos.World, Mat.Id, false) - Pos.World);
        }
    #endif

    #if !(defined DH_TERRAIN) && !(defined VOXY_TERRAIN)
        vec2 PrevCoord = toPrevScreenPos(Pos.Screen.xy, Pos.Screen.z, IsDH, false);
        float WaterDepthMin = uintBitsToFloat(texture(water_depth_minSampler, PrevCoord).r);
        bool IsWater = pow2(WaterDepthMin) < len2(Pos.Player);
        if(IsWater) return Mat;
    #endif

    float NoiseBase = texture(cloudNoise, Pos.World.xz * 0.02).r;
    
    NoiseBase -= clamp(1 - Mat.Lightmap.y, 0, 1); 
    float NdotU = dot(Mat.FlatNormal, gbufferModelView[1].xyz);
    if(Mat.Id == MATERIAL_SHORT_PLANT) {
        Ao *= fract(abs(Pos.World.y)) * 3; // Add snow to bottom of plants
    }
    NoiseBase *= max_component(vec3(0, NdotU, 1 - pow2(Ao))); // Add snow to corners/bottom of blocks


    if(NoiseBase < 0.01) return Mat;

    float NoiseDetail = texture(worleyNoiseTexture, vec3(Pos.World.x, 0, Pos.World.z) * 0.5).r * 0.15;

    // Change sample direction for blocks that don't face up, but only for fine details so that it doesn't disconnect
    vec2 SampleCoords = change_dir(Pos.World, view_player(Mat.FlatNormal, IsDH));
    NoiseDetail -= texture(cloudNoise, SampleCoords * 5).r * 0.05;

    float Noise = NoiseBase - NoiseDetail;
    float IsSnow = step(1 - snowStrength, Noise);
    if(IsSnow < 0.5) return Mat;

    vec3 Normal;
    Normal.xy = (texture(cloudNoise, SampleCoords * 1).gb * 2 - 1) * 0.25;
    Normal.xy += (texture(cloudNoise, SampleCoords * 0.2).gb * 2 - 1) * 0.5;
    Normal.z = sqrt(max(0, 1 - dot(Normal.xy, Normal.xy)));
    Mat.Normal = TBN * Normal;

    // Magic number, controls how "melted" the snow looks
    float Meltyness = SmoothMin(1, pow2(NoiseBase + snowStrength - 0.2), 0.25);
    Mat.F0 = 0.02;
    Mat.Smoothness = 0.21 + (1 - pow2(Meltyness));

    Mat.Albedo = mix(Mat.Albedo, 
        vec3(1),
        pow2(Meltyness)
    );
    return Mat;
}