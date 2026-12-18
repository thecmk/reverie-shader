out Data {
    vec2 lmcoord;
    vec2 texcoord;
    vec4 glcolor;
    flat float Id;
    flat mat3 TBN;
    vec3 ViewPos;
    float chunkFade;
    #if (defined PBR_POM) && (defined GBUFFERS_TERRAIN)
        flat vec2 AtlasScale;
        flat vec2 AtlasOffset;
    #endif
} DataOut;

attribute vec4 at_midBlock;
attribute vec2 mc_Entity;
attribute vec4 at_tangent;
attribute vec4 mc_midTexCoord;

mat3 get_tbn_matrix() {
	mat3 tbn;
	tbn[0] = mat3(gbufferModelViewInverse) * normalize(gl_NormalMatrix * (at_tangent.xyz + vec3(1e-9, 0, 0)));
	tbn[2] = mat3(gbufferModelViewInverse) * normalize(gl_NormalMatrix * gl_Normal);
	tbn[1] = cross(tbn[0], tbn[2]) * sign(at_tangent.w);
	return tbn;
}

void init_generic() {
    gl_Position = ftransform();

    gl_Position.xy += taaJitter * gl_Position.w;

    DataOut.texcoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    DataOut.lmcoord = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
    DataOut.lmcoord = max(DataOut.lmcoord * 1.06667 - 0.0648, 0);
    
    DataOut.glcolor = gl_Color;

    DataOut.Id = mc_Entity.x - 10000.0;
    #ifdef DH_TERRAIN
        switch(dhMaterialId) {
        case DH_BLOCK_WATER:
            DataOut.Id = MATERIAL_WATER;
            break;
        case DH_BLOCK_LEAVES:
            DataOut.Id = MATERIAL_LEAVES;
            break;
        case DH_BLOCK_UNKNOWN:
            if(abs(gl_Color.b - gl_Color.g) > 0.01) { // Is grass/vegetation 
                DataOut.Id = MATERIAL_SHORT_PLANT;
            } else { // Otherwise, probably some block that needs SSS
                DataOut.Id = MATERIAL_SSS_STRONG;
            }
            break;
        default:
            DataOut.Id = 0;
            break;
        }
    #endif
    DataOut.TBN[0] = normalize(gbufferModelView[0].xyz);
    DataOut.TBN[1] = normalize(gbufferModelView[2].xyz);
    DataOut.TBN[2] = normalize(gl_NormalMatrix * gl_Normal);

    DataOut.ViewPos = (gl_ModelViewMatrix * gl_Vertex).xyz;

    #if (defined IRIS_FEATURE_FADE_VARIABLE) && !(defined DH_TERRAIN)
        DataOut.chunkFade = mc_chunkFade == -1 ? 1 : mc_chunkFade;
    #endif

    #if (defined PBR_POM) && (defined GBUFFERS_TERRAIN)
        vec2 midcoord = (gl_TextureMatrix[0] *  mc_midTexCoord).xy;
        DataOut.AtlasScale = abs(DataOut.texcoord - midcoord) * 2;
        DataOut.AtlasOffset = min(DataOut.texcoord, 2 * midcoord - DataOut.texcoord);
    #endif
}
