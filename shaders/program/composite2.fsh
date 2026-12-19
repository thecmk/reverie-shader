#include "/lib/all_the_libs.glsl"

noperspective in vec2 texcoord;
flat in vec3 LightColorDirect; // This needs to be initialized in the vertex stage of the pass

#include "/generic/water.glsl"
#include "/generic/shadow/main.glsl"

#include "/generic/sky.glsl"
#include "/generic/shadow/vl.glsl"
#include "/generic/fog.glsl"
#include "/generic/clouds.glsl"
#include "/generic/reflections.glsl"
#include "/generic/post/taa.glsl"


/* RENDERTARGETS:0,6,12 */
layout(location = 0) out vec4 Color;
layout(location = 1) out vec4 TemporalClouds;
layout(location = 2) out vec4 TranslucentClear;



// Taken from spectrum: https://github.com/zombye/spectrum
vec3 refract2(vec3 I, vec3 N, vec3 NF, float eta) {
    float NoI = dot(N, I);
    float k = 1.0 - eta * eta * (1.0 - NoI * NoI);
    if (k < 0.0) {
        return vec3(0.0);
    } else {
        float sqrtk = sqrt(k);
        vec3 R = (eta * dot(NF, I) + sqrtk) * NF - (eta * NoI + sqrtk) * N;
        return normalize(R * sqrt(abs(NoI)) + eta * I);
    }
}

void blend_clouds(inout vec4 Color, vec4 TemporalClouds, float Dist) {
    if(Dist < 1e6) {
        Color.rgb = blend_vl(Color.rgb, TemporalClouds);
    }
}

void blend_translucents(inout vec4 Color, vec4 TranslucentData, mat2x3 TranslucentsVlResult, float Dist) {
    if(Dist < 1e6) {
        Color.rgb = blend_vl(Color.rgb, TranslucentsVlResult);
        Color.rgb = Color.rgb * (1-TranslucentData.a) + TranslucentData.rgb;
    }
}


void blend_water(inout vec4 Color, mat2x3 WaterVlResult, float Dist, bool IsSnellsWindowReflection, float Fade) {
    if(Dist < 1e6) {
        if(IsSnellsWindowReflection) Color.rgb = vec3(0);
        Color.rgb = mix(Color.rgb, blend_vl(Color.rgb, WaterVlResult), Fade);
    }
}

// Performs specular & ssr
vec3 all_reflections(MaterialProperties Mat, Positions Pos, float Dither, bool IsDH) {
    bool IsMetal, IsHardcodedMetal;
    vec3 OutCol = vec3(0);
    mat2x3 Reflectance = get_reflectance(Mat.F0, Mat.Id, Mat.Albedo, IsMetal, IsHardcodedMetal);
    float Smoothness = get_smoothness(Mat.Smoothness, Mat.Id);

    float _ReflectionHit = 0.0;
    if (Smoothness > 0.2) {
        #ifdef ROUGH_REFLECTIONS
        bool RoughReflections = Smoothness < 0.95 && Mat.Id != MATERIAL_WATER;
        #else 
        bool RoughReflections = false;
        #endif

        vec2 Noise; float Roughness;
        if(RoughReflections) { 
            vec2 Noise = blue_noise(gl_FragCoord.xy, true).rg;
            float Roughness = smoothness_to_roughness(Smoothness);
        }
        float RayCount = RoughReflections ? ROUGH_REFLECTIONS_STEPS : 1;
        mat3 TBN = tbn_normal(Mat.Normal);
        for(int i = 1; i <= RayCount; i++) {
            vec3 RefNormal;
            if(RoughReflections) {
                float OffsetAng = (i + Noise.x) * TAU / RayCount;
                vec2 Offset = Noise.y * vec2(cos(OffsetAng), sin(OffsetAng));
                
                RefNormal = TBN * SampleVndf_GGX(Offset * 0.5 + 0.5, -(TBN * Pos.ViewN), vec2(Roughness));
            } else {
                RefNormal = Mat.Normal;
            }
        
            vec3 ReflectionBlendFactor = vec3(Smoothness / RayCount);

            if (IsHardcodedMetal) {
                ReflectionBlendFactor *= fresnel_metals(RefNormal, -Pos.ViewN, Reflectance);
            } else {
                ReflectionBlendFactor *= schlick(RefNormal, -Pos.ViewN, Reflectance[0]);
            }

            if(IsMetal) {
                ReflectionBlendFactor *= Mat.Albedo;
            }
            
            OutCol = ssr(RefNormal, Pos, IsDH, Mat.Lightmap.y, Dither, Smoothness, _ReflectionHit) 
                * ReflectionBlendFactor * Mat.chunkFade;
        }
    }

    // Specular
    if(_ReflectionHit < 0.99) {
        float NdotL = max(dot(sLightPosN, Mat.Normal), 0);
        float Shadow = 0;
        if(NdotL > 1e-6) {
            Shadow = texture(colortex5, Pos.Screen.xy).r * NdotL;
        }
        if (Shadow != 0) {
            #ifdef CLOUDS
                float CloudShadow = pow4(smoothstep(0.6, 1.0, cloud_shadows(Pos.World)));
            #else
                float CloudShadow = 1;
            #endif
            vec3 H = normalize(sLightPosN - Pos.ViewN); // Half-way vector
            vec3 F;
            if (IsHardcodedMetal) {
                F = fresnel_metals(H, -Pos.ViewN, Reflectance);
            }
            else {
                F = schlick(H, -Pos.ViewN, Reflectance[0]);
            }

            vec3 Specular = cook_torrance(-Pos.ViewN, sLightPosN, Mat.Normal, 1 - Smoothness, H, F);

            if(IsMetal) {
                Specular *= Mat.Albedo;
            }

            if(isEyeInWater == 1) {
                Specular *= WaterColor;
            }
            
            OutCol += Specular * LightColorDirect * Shadow * CloudShadow * Mat.chunkFade * (1 - _ReflectionHit);
        }
    }

    return OutCol;
}


void main() {
    bool IsDH;
    float Depth = get_depth(texcoord, IsDH);
    Positions Pos = get_positions(texcoord, Depth, IsDH, true);
    bool IsHand;
    Depth = correct_hand_depth(Depth, IsDH, IsHand);

    if (Depth < 1) {
        mat2x4 GbufferData = mat2x4(texture(colortex1, texcoord), texture(colortex2, texcoord));
        MaterialProperties Mat = unpack_material(GbufferData, IsDH);

        if(Mat.Id == MATERIAL_WATER) {
            Mat.Normal = view_player(Mat.Normal, IsDH);
            mat3 TBN = tbn_normal(Mat.Normal);
            vec3 WaterPos = get_water_parallax(Pos.World, Pos.PlayerN);
            Mat.Normal = TBN * get_water_normal(WaterPos, Mat.Normal);
            Mat.Normal = player_view(Mat.Normal, IsDH);
        }

        // Refraction
        bool IsDH1;
        float Depth1 = get_depth_solid(texcoord, IsDH1);
        Positions Pos1 = get_positions(texcoord, Depth1, IsDH1, true);
        vec3 ScreenPosRef = Pos.Screen.xyz;
        if (Depth != Depth1 && Depth1 < 1) {
            vec3 RefractedDir = refract2(Pos.ViewN, Mat.Normal, Mat.FlatNormal, 0.7518);

            vec3 RefractedPos = Pos1.View + RefractedDir * distance(Pos.View, Pos1.View);
            ScreenPosRef = view_screen(RefractedPos, IsDH1, true);

            vec4 NewDepths;
            if(IsDH1) {
                NewDepths = textureGather(dhDepthTex1, ScreenPosRef.xy, 0);
            } else {
                NewDepths = textureGather(depthtex1, ScreenPosRef.xy, 0);
            }
            float NewDepthClosest = min_component(NewDepths);
            if (NewDepthClosest < Depth)
                ScreenPosRef = Pos.Screen;
            else {
                Depth1 = lerp(NewDepths.x, NewDepths.y, NewDepths.z, NewDepths.w, ScreenPosRef.xy);
            }
        }
        Color = texture(colortex0, ScreenPosRef.xy);

        float Dither = dither(gl_FragCoord.xy, true);


        // Reflections on the material closest to the camera
        if(Mat.Id != MATERIAL_WATER) {
            Color.rgb += all_reflections(Mat, Pos, Dither, IsDH);
        }

        // Enchant glint
        vec4 ArmorGlintData = texture(colortex10, texcoord);
        Color.rgb += ArmorGlintData.rgb * get_luminance_rec2020(Color.rgb) * 20;

        

        // Translucent blending
        float _DistToClouds = 1e6, DistToWater = 1e6, DistToTranslucents = 1e6;
        vec4 TranslucentData;
        mat2x3 TranslucentsVlResult = mat2x3(0,0,0,1,1,1), WaterVlResult = mat2x3(0,0,0,1,1,1);

        // Clouds
        #if (defined CLOUDS) && (defined DIMENSION_OVERWORLD)
            TemporalClouds = temporal_upscale_clouds(Pos1.Screen, IsDH, ivec2(gl_FragCoord.xy), Pos1.Player, Pos1.ViewN, colortex6, _DistToClouds);
        #endif   

        // Translucents
        TranslucentData = texture(colortex12, texcoord);
        if(Mat.Id != MATERIAL_WATER && Depth != Depth1) { 
            TranslucentsVlResult = do_vl(Pos.Player, Pos1.Player, Pos1.PlayerN, Pos1.Screen, Dither, LightColorDirect, IsDH1, VL_SAMPLES, false, false);
        }
        // Water
        #ifndef SNELLS_WINDOW
        if (isEyeInWater != 1) {
        #endif
            #ifdef VOXY
                float WaterDepthMin = length(Pos.View);
                bool IsWater = Mat.Id == MATERIAL_WATER;
            #else
                float WaterDepthMin = uintBitsToFloat(texture(water_depth_minSampler, texcoord).r);
                bool IsWater = pow2(WaterDepthMin) < len2(Pos1.Player);
            #endif
            if(IsWater) {
                DistToWater = WaterDepthMin - 0.1;
                if(isEyeInWater != 1) {
                    WaterVlResult = do_water_vl(Pos.PlayerN * WaterDepthMin, Pos1.Player, Pos.PlayerN, Dither, LightColorDirect, vec3(Pos.Screen.xy, Depth1), IsDH1, 4, VL_WATER_RT);
                }
                
                // Water reflections
                Positions WaterPos = from_norm_len(Pos.PlayerN, WaterDepthMin, IsDH, true);
                MaterialProperties WaterMat = Mat;

                if(Mat.Id != MATERIAL_WATER) { // If there's something else in front of the water
                    WaterMat.Id = MATERIAL_WATER; 

                    // Reconstruct water normal
                    vec3 ndx = dFdx(WaterPos.PlayerN * WaterDepthMin);
                    vec3 ndy = dFdy(WaterPos.PlayerN * WaterDepthMin);
                    vec3 WaterNormal = normalize(cross(ndx, ndy));
                    WaterMat.Normal = WaterNormal;
                    mat3 TBN = tbn_normal(WaterMat.Normal);
                    vec3 WaterParallaxPos = get_water_parallax(WaterPos.World, WaterPos.PlayerN);
                    WaterMat.Normal = TBN * get_water_normal(WaterParallaxPos, WaterMat.Normal);
                    WaterMat.Normal = any(isnan(WaterMat.Normal)) ? vec3(1e-6, 1, 1e-6) : WaterMat.Normal;
                    WaterMat.Normal = player_view(WaterMat.Normal, IsDH);
                }

                WaterVlResult[0] += all_reflections(WaterMat, WaterPos, Dither, IsDH);
            }
        #ifndef SNELLS_WINDOW
        }
        #endif

        bool IsSnellsWindowReflection = false;
        #ifdef SNELLS_WINDOW
            if(isEyeInWater == 1 && (IsWater || Depth == 1)) {
                vec3 RefDir = refract(Pos.ViewN, Mat.Normal, 1.33333);
                IsSnellsWindowReflection = dot(RefDir, gbufferModelView[1].xyz) <= 0;
            }
        #endif

        DistToTranslucents = length(Pos.Player) + 0.01; // bias fixes translucents underwater
        // Actually blend
        if (_DistToClouds >= DistToWater && _DistToClouds >= DistToTranslucents) {
            blend_clouds(Color, TemporalClouds, _DistToClouds);
            if (DistToWater >= DistToTranslucents) {
                blend_water(Color, WaterVlResult, DistToWater, IsSnellsWindowReflection, Mat.chunkFade);
                blend_translucents(Color, TranslucentData, TranslucentsVlResult, DistToTranslucents);
            } else {
                blend_translucents(Color, TranslucentData, TranslucentsVlResult, DistToTranslucents);
                blend_water(Color, WaterVlResult, DistToWater, IsSnellsWindowReflection, Mat.chunkFade);
            }
        }
        else if (DistToWater >= _DistToClouds && DistToWater >= DistToTranslucents) {
            blend_water(Color, WaterVlResult, DistToWater, IsSnellsWindowReflection, Mat.chunkFade);
            if (_DistToClouds >= DistToTranslucents) {
                blend_clouds(Color, TemporalClouds, _DistToClouds);
                blend_translucents(Color, TranslucentData, TranslucentsVlResult, DistToTranslucents);
            } else {
                blend_translucents(Color, TranslucentData, TranslucentsVlResult, DistToTranslucents);
                blend_clouds(Color, TemporalClouds, _DistToClouds);
            }
        }
        else {
            blend_translucents(Color, TranslucentData, TranslucentsVlResult, DistToTranslucents);
            if (_DistToClouds >= DistToWater) {
                blend_clouds(Color, TemporalClouds, _DistToClouds);
                blend_water(Color, WaterVlResult, DistToWater, IsSnellsWindowReflection, Mat.chunkFade);
            } else {
                blend_water(Color, WaterVlResult, DistToWater, IsSnellsWindowReflection, Mat.chunkFade);
                blend_clouds(Color, TemporalClouds, _DistToClouds);
            }
        }

        #ifdef PUDDLES
            float _PuddleStrength = 0;
            MaterialProperties PuddleMat = get_puddles(Pos, Mat, Color.rgb, _PuddleStrength);
            if(_PuddleStrength > 0.01) {
                Color.rgb += all_reflections(PuddleMat, Pos, Dither, IsDH) * _PuddleStrength;
            }
        #endif        
    }
    else {
        // If Depth is 1 then we just do clouds & sky
        Color = texture(colortex0, texcoord);

        #ifdef CLOUDS
            float _DistToClouds;
            TemporalClouds = temporal_upscale_clouds(Pos.Screen, IsDH, ivec2(gl_FragCoord.xy), Pos.Player, Pos.ViewN, colortex6, _DistToClouds);
            Color.rgb = blend_vl(Color.rgb, TemporalClouds);
        #endif   
    }

    // Clear
    TranslucentClear = vec4(0);
}
