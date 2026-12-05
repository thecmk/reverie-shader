#if IRIS_VERSION >= 11200 || (defined DEBUG_FORCE_REALTIME_SETTINGS) || (defined IS_IRIS_ADDITIONS)
    #define const_not_rt 
#else
    #define const_not_rt const
#endif

const_not_rt vec3 SunColor = srgb_rec2020(vec3(c_SUN_R, c_SUN_G, c_SUN_B) * 16);
const_not_rt vec3 DayAmbientColor = srgb_rec2020(vec3(c_DAY_AMBIENT_R, c_DAY_AMBIENT_G, c_DAY_AMBIENT_B) * 12);
const_not_rt vec3 MoonColor = srgb_rec2020(vec3(c_MOON_R, c_MOON_G, c_MOON_B) * 0.25);
const_not_rt vec3 TorchlightColor = srgb_rec2020(vec3(c_LIGHTMAP_R, c_LIGHTMAP_G, c_LIGHTMAP_B));
const_not_rt vec3 WaterColor = vec3(c_WATER_SCATTERING_R, c_WATER_SCATTERING_G, c_WATER_SCATTERING_B) * 1e-1 * REC709_REC2020;
const_not_rt vec3 WaterAbsorbtion = vec3(c_WATER_ABSORBTION_R, c_WATER_ABSORBTION_G, c_WATER_ABSORBTION_B) * REC709_REC2020;
const_not_rt vec3 PurkinjeTint = vec3(c_PURKINJE_R, c_PURKINJE_G, c_PURKINJE_B) * REC709_REC2020;

vec3 MinLight = srgb_rec2020(vec3(c_MIN_LIGHT)) + nightVision * 0.01;
vec3 NightAmbientColor = srgb_rec2020(vec3(c_NIGHT_AMBIENT_R, c_NIGHT_AMBIENT_G, c_NIGHT_AMBIENT_B) * 0.75) + nightVision * 2;