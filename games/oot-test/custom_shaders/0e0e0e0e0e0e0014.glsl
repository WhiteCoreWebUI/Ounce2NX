// Replacement for the turf colour shaders 1019c4564aa0d265 (turf1, mesh
// 3fa631a86435d3e8) and 96dbc0392691b437 (turf4, mesh edeefae4c37b0257): the
// same code. Each turf card is one triangle whose three corners carry their own
// normal, ambient colours and ambient occlusion (the first corner as low as
// 0.4), and the texture's colour is darkened toward v = 0.8 by
// 0.365 + 0.635 sqrt(1 - v). The mesh shader keeps cards far out at the same
// size on screen, so on hills facing the camera each far card showed as a scale
// with a light top and a dark corner, in rows. Here those inputs are taken at
// the card's centre with distance, so far cards shade as one and run together
// like the near grass; near ones are the game's. Nothing else changes.
#version 450 core
#extension GL_ARB_gpu_shader_int64 : enable
#extension GL_ARB_shader_ballot : enable
#extension GL_ARB_shader_group_vote : enable
#extension GL_EXT_shader_image_load_formatted : enable
#extension GL_EXT_texture_shadow_lod : enable
#extension GL_ARB_fragment_shader_interlock : enable
#extension GL_NV_viewport_array2 : enable
#pragma optionNV(fastmath off)

const int undef = 0;

layout (binding = 0, std140) uniform _support_buffer
{
    uint alpha_test;
    uint is_bgra[8];
    precise vec4 viewport_inverse;
    precise vec4 viewport_size;
    int frag_scale_count;
    precise float render_scale[73];
    ivec4 tfe_offset;
    int tfe_vertex_count;
} support_buffer;

layout (binding = 1, std140) uniform _fp_c9
{
    precise vec4 data[4096];
} fp_c9;

layout (binding = 2, std140) uniform _fp_c6
{
    precise vec4 data[4096];
} fp_c6;

layout (binding = 3, std140) uniform _fp_c3
{
    precise vec4 data[4096];
} fp_c3;

layout (binding = 4, std140) uniform _fp_c0
{
    precise vec4 data[4096];
} fp_c0;

layout (binding = 5, std140) uniform _fp_c1
{
    precise vec4 data[4096];
} fp_c1;

layout (binding = 6, std140) uniform _fp_c4
{
    precise vec4 data[4096];
} fp_c4;

layout (binding = 7, std140) uniform _fp_c8
{
    precise vec4 data[4096];
} fp_c8;

layout (binding = 8, std140) uniform _fp_c5
{
    precise vec4 data[4096];
} fp_c5;

layout (binding = 9, std140) uniform _fp_c7
{
    precise vec4 data[4096];
} fp_c7;

layout (binding = 0, std430) buffer _fp_s0
{
    uint data[];
} fp_s0;

layout (binding = 1, std430) buffer _fp_s1
{
    uint data[];
} fp_s1;

layout (binding = 0) uniform sampler2D fp_t_tcb_20;
layout (binding = 1) uniform sampler2D fp_t_tcb_2A;
layout (binding = 2) uniform sampler2D fp_t_tcb_2C;
layout (binding = 3) uniform sampler2D fp_t_tcb_24;
layout (binding = 4) uniform sampler2DArray fp_t_tcb_8;
layout (binding = 5) uniform sampler2D fp_t_tcb_32;
layout (binding = 6) uniform samplerCube fp_t_tcb_2E;
layout (binding = 7) uniform sampler3D fp_t_tcb_22;
layout (location = 0) flat in vec4 in_attr0;
layout (location = 1) in vec4 in_attr1;
layout (location = 3) in vec4 in_attr3;
layout (location = 4) in vec4 in_attr4;
layout (location = 7) in vec4 in_attr7;
layout (location = 10) in vec4 in_attr10;
layout (location = 11) in vec4 in_attr11;

layout (location = 0) out vec4 out_attr0;


void main()
{
    precise float temp_0;
    precise float temp_1;
    precise float temp_2;
    precise float temp_3;
    precise float temp_4;
    precise float temp_5;
    precise float temp_6;
    precise float temp_7;
    precise float temp_8;
    precise float temp_9;
    precise float temp_10;
    precise vec4 temp_11;
    precise float temp_12;
    precise float temp_13;
    precise float temp_14;
    precise float temp_15;
    precise vec3 temp_16;
    precise vec3 temp_17;
    precise vec4 temp_18;
    precise float temp_19;
    precise float temp_20;
    precise float temp_21;
    precise float temp_22;
    precise float temp_23;
    precise float temp_24;
    precise float temp_25;
    precise float temp_26;
    precise float temp_27;
    precise float temp_28;
    precise float temp_29;
    precise float temp_30;
    precise float temp_31;
    precise float temp_32;
    precise float temp_33;
    precise float temp_34;
    int temp_35;
    precise float temp_36;
    precise float temp_37;
    precise float temp_38;
    precise float temp_39;
    precise float temp_40;
    precise float temp_41;
    precise float temp_42;
    precise float temp_43;
    precise float temp_44;
    precise float temp_45;
    precise float temp_46;
    precise float temp_47;
    precise float temp_48;
    precise float temp_49;
    bool temp_50;
    int temp_51;
    precise float temp_52;
    precise float temp_53;
    precise float temp_54;
    precise float temp_55;
    precise float temp_56;
    precise float temp_57;
    precise float temp_58;
    precise float temp_59;
    precise float temp_60;
    int temp_61;
    precise float temp_62;
    precise float temp_63;
    precise float temp_64;
    precise float temp_65;
    int temp_66;
    precise float temp_67;
    precise float temp_68;
    precise float temp_69;
    bool temp_70;
    precise float temp_71;
    precise float temp_72;
    precise float temp_73;
    precise float temp_74;
    precise float temp_75;
    precise float temp_76;
    precise float temp_77;
    bool temp_78;
    precise float temp_79;
    precise float temp_80;
    precise float temp_81;
    precise float temp_82;
    precise float temp_83;
    precise float temp_84;
    precise float temp_85;
    precise float temp_86;
    precise float temp_87;
    precise float temp_88;
    precise float temp_89;
    precise float temp_90;
    precise float temp_91;
    precise float temp_92;
    precise float temp_93;
    precise float temp_94;
    precise float temp_95;
    precise float temp_96;
    precise float temp_97;
    precise float temp_98;
    precise float temp_99;
    precise float temp_100;
    precise float temp_101;
    precise float temp_102;
    precise float temp_103;
    precise float temp_104;
    precise float temp_105;
    precise float temp_106;
    precise float temp_107;
    precise float temp_108;
    precise float temp_109;
    precise float temp_110;
    precise float temp_111;
    precise float temp_112;
    precise float temp_113;
    precise float temp_114;
    precise float temp_115;
    precise float temp_116;
    precise float temp_117;
    precise float temp_118;
    precise float temp_119;
    precise float temp_120;
    precise float temp_121;
    precise float temp_122;
    precise float temp_123;
    precise float temp_124;
    precise float temp_125;
    precise float temp_126;
    precise float temp_127;
    precise float temp_128;
    precise float temp_129;
    precise float temp_130;
    precise float temp_131;
    precise float temp_132;
    int temp_133;
    int temp_134;
    int temp_135;
    precise float temp_136;
    precise float temp_137;
    precise float temp_138;
    precise float temp_139;
    precise float temp_140;
    precise float temp_141;
    precise float temp_142;
    int temp_143;
    int temp_144;
    int temp_145;
    int temp_146;
    precise float temp_147;
    precise float temp_148;
    precise float temp_149;
    precise float temp_150;
    precise float temp_151;
    precise float temp_152;
    precise float temp_153;
    precise float temp_154;
    precise float temp_155;
    int temp_156;
    precise float temp_157;
    int temp_158;
    precise float temp_159;
    precise float temp_160;
    int temp_161;
    precise float temp_162;
    precise float temp_163;
    precise float temp_164;
    precise float temp_165;
    precise float temp_166;
    precise float temp_167;
    precise float temp_168;
    precise float temp_169;
    precise float temp_170;
    precise float temp_171;
    precise float temp_172;
    int temp_173;
    int temp_174;
    int temp_175;
    int temp_176;
    precise float temp_177;
    precise float temp_178;
    precise float temp_179;
    precise float temp_180;
    precise float temp_181;
    precise float temp_182;
    precise float temp_183;
    precise float temp_184;
    precise float temp_185;
    int temp_186;
    int temp_187;
    int temp_188;
    precise float temp_189;
    int temp_190;
    precise float temp_191;
    precise float temp_192;
    int temp_193;
    precise float temp_194;
    precise float temp_195;
    precise float temp_196;
    precise float temp_197;
    precise float temp_198;
    precise float temp_199;
    precise float temp_200;
    precise float temp_201;
    precise float temp_202;
    precise float temp_203;
    int temp_204;
    bool temp_205;
    precise float temp_206;
    precise float temp_207;
    precise float temp_208;
    precise float temp_209;
    precise float temp_210;
    precise float temp_211;
    precise float temp_212;
    int temp_213;
    int temp_214;
    precise float temp_215;
    precise float temp_216;
    precise float temp_217;
    precise float temp_218;
    precise float temp_219;
    precise float temp_220;
    precise float temp_221;
    precise float temp_222;
    precise float temp_223;
    precise float temp_224;
    precise float temp_225;
    precise float temp_226;
    int temp_227;
    precise float temp_228;
    precise float temp_229;
    precise float temp_230;
    precise float temp_231;
    precise float temp_232;
    precise float temp_233;
    precise float temp_234;
    precise float temp_235;
    precise float temp_236;
    precise float temp_237;
    precise float temp_238;
    precise float temp_239;
    precise float temp_240;
    precise float temp_241;
    precise float temp_242;
    int temp_243;
    precise float temp_244;
    precise float temp_245;
    precise float temp_246;
    precise float temp_247;
    int temp_248;
    int temp_249;
    int temp_250;
    int temp_251;
    precise float temp_252;
    precise float temp_253;
    precise float temp_254;
    precise float temp_255;
    precise float temp_256;
    precise float temp_257;
    precise float temp_258;
    precise float temp_259;
    precise float temp_260;
    precise float temp_261;
    precise float temp_262;
    precise float temp_263;
    precise float temp_264;
    precise float temp_265;
    precise float temp_266;
    precise float temp_267;
    precise float temp_268;
    precise float temp_269;
    precise float temp_270;
    precise float temp_271;
    precise float temp_272;
    precise float temp_273;
    precise float temp_274;
    precise float temp_275;
    precise float temp_276;
    precise float temp_277;
    precise float temp_278;
    precise float temp_279;
    precise float temp_280;
    precise float temp_281;
    precise float temp_282;
    precise float temp_283;
    precise float temp_284;
    precise float temp_285;
    precise float temp_286;
    precise float temp_287;
    precise float temp_288;
    precise float temp_289;
    precise float temp_290;
    precise float temp_291;
    precise float temp_292;
    precise float temp_293;
    precise float temp_294;
    precise float temp_295;
    precise float temp_296;
    precise float temp_297;
    precise float temp_298;
    precise float temp_299;
    precise float temp_300;
    bool temp_301;
    precise float temp_302;
    precise float temp_303;
    precise float temp_304;
    precise float temp_305;
    precise float temp_306;
    precise float temp_307;
    bool temp_308;
    precise float temp_309;
    precise float temp_310;
    precise float temp_311;
    precise float temp_312;
    precise float temp_313;
    precise float temp_314;
    precise float temp_315;
    precise float temp_316;
    precise float temp_317;
    precise float temp_318;
    precise float temp_319;
    precise float temp_320;
    precise float temp_321;
    precise float temp_322;
    precise float temp_323;
    precise float temp_324;
    precise float temp_325;
    precise float temp_326;
    precise float temp_327;
    bool temp_328;
    precise float temp_329;
    precise float temp_330;
    precise float temp_331;
    precise float temp_332;
    precise float temp_333;
    precise float temp_334;
    int temp_335;
    precise float temp_336;
    precise float temp_337;
    precise float temp_338;
    precise float temp_339;
    precise float temp_340;
    precise float temp_341;
    precise float temp_342;
    precise float temp_343;
    precise float temp_344;
    precise float temp_345;
    precise float temp_346;
    precise float temp_347;
    precise float temp_348;
    precise float temp_349;
    precise float temp_350;
    precise float temp_351;
    precise float temp_352;
    precise float temp_353;
    precise float temp_354;
    precise float temp_355;
    precise float temp_356;
    precise float temp_357;
    precise float temp_358;
    precise float temp_359;
    precise float temp_360;
    precise float temp_361;
    precise float temp_362;
    precise float temp_363;
    precise float temp_364;
    precise float temp_365;
    precise float temp_366;
    precise float temp_367;
    precise float temp_368;
    precise float temp_369;
    precise float temp_370;
    precise float temp_371;
    precise float temp_372;
    precise float temp_373;
    precise float temp_374;
    precise float temp_375;
    precise float temp_376;
    precise float temp_377;
    precise float temp_378;
    precise float temp_379;
    precise float temp_380;
    precise float temp_381;
    precise float temp_382;
    precise float temp_383;
    precise float temp_384;
    precise float temp_385;
    int temp_386;
    uint temp_387;
    precise float temp_388;
    bool temp_389;
    bool temp_390;
    precise float temp_391;
    precise float temp_392;
    precise float temp_393;
    precise float temp_394;
    precise float temp_395;
    precise float temp_396;
    precise float temp_397;
    precise float temp_398;
    precise float temp_399;
    precise float temp_400;
    precise float temp_401;
    precise float temp_402;
    precise float temp_403;
    precise float temp_404;
    precise float temp_405;
    precise float temp_406;
    precise float temp_407;
    precise float temp_408;
    precise float temp_409;
    precise float temp_410;
    precise float temp_411;
    precise float temp_412;
    precise float temp_413;
    precise float temp_414;
    precise float temp_415;
    precise float temp_416;
    precise float temp_417;
    precise float temp_418;
    precise float temp_419;
    precise float temp_420;
    precise float temp_421;
    precise float temp_422;
    precise float temp_423;
    precise float temp_424;
    precise float temp_425;
    precise float temp_426;
    precise float temp_427;
    precise float temp_428;
    precise float temp_429;
    precise float temp_430;
    precise float temp_431;
    precise float temp_432;
    precise float temp_433;
    precise float temp_434;
    precise float temp_435;
    precise float temp_436;
    precise float temp_437;
    precise float temp_438;
    precise float temp_439;
    precise float temp_440;
    precise float temp_441;
    precise float temp_442;
    precise float temp_443;
    precise float temp_444;
    precise float temp_445;
    precise float temp_446;
    precise float temp_447;
    precise float temp_448;
    precise float temp_449;
    precise float temp_450;
    precise float temp_451;
    precise float temp_452;
    precise float temp_453;
    precise float temp_454;
    precise float temp_455;
    precise float temp_456;
    precise float temp_457;
    precise float temp_458;
    precise float temp_459;
    precise float temp_460;
    precise float temp_461;
    precise float temp_462;
    precise float temp_463;
    precise float temp_464;
    precise float temp_465;
    precise float temp_466;
    int temp_467;
    precise float temp_468;
    precise float temp_469;
    precise float temp_470;
    precise float temp_471;
    precise float temp_472;
    precise float temp_473;
    precise float temp_474;
    int temp_475;
    int temp_476;
    int temp_477;
    precise float temp_478;
    int temp_479;
    precise float temp_480;
    precise float temp_481;
    int temp_482;
    precise float temp_483;
    precise float temp_484;
    int temp_485;
    precise float temp_486;
    precise float temp_487;
    precise float temp_488;
    precise float temp_489;
    int temp_490;
    int temp_491;
    int temp_492;
    int temp_493;
    int temp_494;
    precise float temp_495;
    precise float temp_496;
    precise float temp_497;
    precise float temp_498;
    precise float temp_499;
    precise float temp_500;
    precise float temp_501;
    precise float temp_502;
    precise float temp_503;
    precise float temp_504;
    precise float temp_505;
    int temp_506;
    int temp_507;
    precise float temp_508;
    precise float temp_509;
    precise float temp_510;
    precise float temp_511;
    precise float temp_512;
    precise float temp_513;
    int temp_514;
    bool temp_515;
    precise float temp_516;
    precise float temp_517;
    precise float temp_518;
    precise float temp_519;
    precise float temp_520;
    precise float temp_521;
    precise float temp_522;
    precise float temp_523;
    precise float temp_524;
    precise vec4 temp_525;
    precise vec4 temp_526;
    precise float temp_527;
    precise float temp_528;
    precise float temp_529;
    precise float temp_530;
    precise float temp_531;
    precise float temp_532;
    precise float temp_533;
    precise float temp_534;
    precise float temp_535;
    precise float temp_536;
    precise float temp_537;
    precise float temp_538;
    precise float temp_539;
    precise float temp_540;
    precise float temp_541;
    precise float temp_542;
    precise float temp_543;
    precise float temp_544;
    precise float temp_545;
    precise float temp_546;
    precise float temp_547;
    precise float temp_548;
    precise float temp_549;
    precise float temp_550;
    precise float temp_551;
    precise float temp_552;
    precise float temp_553;
    precise float temp_554;
    precise float temp_555;
    precise float temp_556;
    precise float temp_557;
    precise vec3 temp_558;
    int temp_559;
    precise float temp_560;
    precise float temp_561;
    precise float temp_562;
    precise float temp_563;
    precise float temp_564;
    precise float temp_565;
    precise float temp_566;
    precise float temp_567;
    precise float temp_568;
    precise float temp_569;
    precise float temp_570;
    precise float temp_571;
    precise float temp_572;
    precise float temp_573;
    precise float temp_574;
    precise float temp_575;
    temp_515 = false;
    temp_390 = false;
    temp_389 = false;
    temp_0 = in_attr4.y;
    temp_1 = in_attr4.x;
    temp_2 = in_attr4.z;
    temp_3 = in_attr7.y;
    temp_4 = gl_FragCoord.y * fp_c3.data[18].w;
    temp_5 = fma(fp_c4.data[4].z, fp_c3.data[1].z, fma(fp_c4.data[4].x, fp_c3.data[1].x, fp_c4.data[4].y * fp_c3.data[1].y)) + fp_c3.data[1].w + fma(temp_2, fp_c3.data[1].z, fma(temp_1, fp_c3.data[1].x, temp_0 * fp_c3.data[1].y));
    temp_6 = fma(fp_c4.data[4].z, fp_c3.data[0].z, fma(fp_c4.data[4].x, fp_c3.data[0].x, fp_c4.data[4].y * fp_c3.data[0].y)) + fp_c3.data[0].w + fma(temp_2, fp_c3.data[0].z, fma(temp_1, fp_c3.data[0].x, temp_0 * fp_c3.data[0].y));
    temp_7 = fma(fp_c4.data[4].z, fp_c3.data[2].z, fma(fp_c4.data[4].x, fp_c3.data[2].x, fp_c4.data[4].y * fp_c3.data[2].y)) + fp_c3.data[2].w + fma(temp_2, fp_c3.data[2].z, fma(temp_1, fp_c3.data[2].x, temp_0 * fp_c3.data[2].y));
    temp_8 = 1.0 / (fma(temp_7, fp_c3.data[40].z, fma(temp_6, fp_c3.data[40].x, temp_5 * fp_c3.data[40].y)) + fp_c3.data[40].w);
    temp_9 = 1.0 / (fma(temp_7, fp_c3.data[37].z, fma(temp_6, fp_c3.data[37].x, temp_5 * fp_c3.data[37].y)) + fp_c3.data[37].w);
    temp_10 = gl_FragCoord.x * fp_c3.data[18].z;
    temp_11 = texture(fp_t_tcb_20, vec2(temp_10, temp_4)).xyzw;
    temp_12 = temp_11.x;
    temp_13 = temp_11.y;
    temp_14 = texture(fp_t_tcb_2A, vec2((fma(temp_7, fp_c3.data[35].z, fma(temp_6, fp_c3.data[35].x, temp_5 * fp_c3.data[35].y)) + fp_c3.data[35].w) * temp_9, (fma(temp_7, fp_c3.data[36].z, fma(temp_6, fp_c3.data[36].x, temp_5 * fp_c3.data[36].y)) + fp_c3.data[36].w) * temp_9)).x;
    temp_15 = texture(fp_t_tcb_2C, vec2((fma(temp_7, fp_c3.data[38].z, fma(temp_6, fp_c3.data[38].x, temp_5 * fp_c3.data[38].y)) + fp_c3.data[38].w) * temp_8, (fma(temp_7, fp_c3.data[39].z, fma(temp_6, fp_c3.data[39].x, temp_5 * fp_c3.data[39].y)) + fp_c3.data[39].w) * temp_8)).x;
    temp_16 = texture(fp_t_tcb_24, vec2(temp_10, temp_4)).yzw;
    temp_17 = texture(fp_t_tcb_8, vec3(in_attr7.x, temp_3, float(int(clamp(uint(max(roundEven(in_attr7.z), 0.0)), 0u, 0xFFFFu))))).xyz;
    temp_18 = texture(fp_t_tcb_32, vec2(temp_10, temp_4)).xyzw;
    temp_19 = temp_18.z;
    temp_20 = temp_18.w;
    // o2n: far cards shaded as one. The card's own inputs (normal, its two
    // ambient colours, its ambient occlusion and the height term of the
    // texture's colour) are taken at the card's centre, worked out from their
    // screen derivatives against the card's UVs (1,0.8 / 0,0.5 / 0.5,0), more
    // so the farther the pixel: none before c6[60].z, all past c6[60].w, the
    // range over which the game fades the grass shadow map out.
    float o2n_z0 = fp_c6.data[60].z, o2n_z1 = fp_c6.data[60].w;
    if (!(o2n_z1 > o2n_z0)) { o2n_z0 = 10.0; o2n_z1 = 30.0; }
    float o2n_f = clamp(((-(temp_7)) - o2n_z0) / (o2n_z1 - o2n_z0), 0.0, 1.0);
    vec2 o2n_uv = in_attr7.xy;
    vec2 o2n_ux = dFdx(o2n_uv);
    vec2 o2n_uy = dFdy(o2n_uv);
    float o2n_det = o2n_ux.x * o2n_uy.y - o2n_ux.y * o2n_uy.x;
    vec2 o2n_dv = vec2(0.5, 0.433333337) - o2n_uv;
    vec2 o2n_s = abs(o2n_det) > 1.0e-10
        ? vec2(o2n_dv.x * o2n_uy.y - o2n_dv.y * o2n_uy.x, o2n_ux.x * o2n_dv.y - o2n_ux.y * o2n_dv.x) / o2n_det
        : vec2(0.0);
    o2n_s *= o2n_f;
    vec3 o2n_n = in_attr3.xyz + dFdx(in_attr3.xyz) * o2n_s.x + dFdy(in_attr3.xyz) * o2n_s.y;
    vec3 o2n_a10 = in_attr10.xyz + dFdx(in_attr10.xyz) * o2n_s.x + dFdy(in_attr10.xyz) * o2n_s.y;
    vec3 o2n_a11 = in_attr11.xyz + dFdx(in_attr11.xyz) * o2n_s.x + dFdy(in_attr11.xyz) * o2n_s.y;
    float o2n_ao = in_attr1.x + dFdx(in_attr1.x) * o2n_s.x + dFdy(in_attr1.x) * o2n_s.y;
    temp_21 = o2n_n.y;
    temp_22 = o2n_n.x;
    temp_23 = o2n_n.z;
    temp_24 = in_attr0.x;
    temp_25 = clamp(0.0 + mix(temp_3, 0.433333337, o2n_f), 0.0, 1.0);
    temp_26 = o2n_a10.z;
    temp_27 = o2n_a10.x;
    temp_28 = o2n_a11.x;
    temp_29 = o2n_a10.y;
    temp_30 = o2n_a11.z;
    temp_31 = o2n_a11.y;
    temp_32 = temp_0 + fp_c4.data[4].y;
    temp_33 = fma(sqrt((-(temp_25)) + 1.0), 0.63499999, 0.36500001);
    temp_34 = inversesqrt(fma(temp_23, temp_23, fma(temp_22, temp_22, temp_21 * temp_21)));
    temp_35 = (int(floatBitsToUint(temp_24) >> 8) & 255) * 5 + int(min(uint(floatBitsToInt(temp_24) & 255), 3u)) << 4;
    temp_36 = fma(sqrt(temp_25), (-(fp_c8.data[23].y)) + 1.0, fp_c8.data[23].y);
    temp_37 = temp_21 * temp_34;
    temp_38 = temp_22 * temp_34;
    temp_39 = temp_23 * temp_34;
    temp_40 = fma(temp_39, fp_c3.data[12].z, fma(temp_38, fp_c3.data[12].x, temp_37 * fp_c3.data[12].y));
    temp_41 = fma(temp_40, 0.5, 0.5);
    temp_42 = temp_29 + (-(temp_31));
    temp_43 = fma(temp_41, temp_26 + (-(temp_30)), temp_30);
    temp_44 = clamp(0.0 + temp_40, 0.0, 1.0) * clamp(0.0 + temp_40, 0.0, 1.0) * 0.200000003;
    temp_45 = fma(temp_27, temp_44, fma(temp_41, temp_27 + (-(temp_28)), temp_28));
    temp_46 = fma(temp_26, temp_44, temp_43);
    temp_47 = fma(temp_29, temp_44, fma(temp_41, temp_42, temp_31));
    temp_48 = min(max(0.0, temp_11.w), 4.5999999);
    temp_49 = min((-(temp_7)), temp_13) > max(temp_12, fp_c3.data[14].x) ? (-(temp_32)) + (temp_11.z + fp_c3.data[12].w) : 0.0;
    temp_50 = temp_49 > 0.0;
    temp_51 = int(trunc(temp_48));
    temp_52 = temp_43;
    temp_53 = temp_44;
    temp_54 = temp_42;
    if (!temp_50)
    {
        temp_52 = fp_c6.data[5].y;
        temp_53 = fp_c6.data[5].z;
        temp_54 = fp_c6.data[5].x;
    }
    temp_55 = temp_52;
    temp_56 = temp_53;
    temp_57 = temp_54;
    temp_58 = temp_56;
    temp_59 = temp_57;
    temp_60 = temp_55;
    if (!(!temp_50))
    {
        temp_61 = temp_51 << 5;
        temp_62 = temp_49 * (1.0 / (-(fp_c6.data[23].y))) * fp_c6.data[(int(uint(temp_61) >> 4)) + 46].x;
        temp_58 = exp2(temp_62 * (-(fp_c6.data[(int(uint(temp_61) >> 4)) + 45].z))) * fp_c6.data[5].z;
        temp_59 = exp2(temp_62 * (-(fp_c6.data[(int(uint(temp_61) >> 4)) + 45].x))) * fp_c6.data[5].x;
        temp_60 = exp2(temp_62 * (-(fp_c6.data[(int(uint(temp_61) >> 4)) + 45].y))) * fp_c6.data[5].y;
    }
    temp_63 = temp_58;
    temp_64 = temp_59;
    temp_65 = temp_60;
    temp_66 = (min(max(0, int(trunc(log2(max(temp_7 * fp_c3.data[151].x, 1.0)) * 0.693147182 * fp_c3.data[150].w))), floatBitsToInt(fp_c3.data[149].z) + -1) * floatBitsToInt(fp_c3.data[148].y) + min(max(0, int(trunc(temp_4 * float(floatBitsToInt(fp_c3.data[148].x))))), floatBitsToInt(fp_c3.data[148].x) + -1) * floatBitsToInt(fp_c3.data[149].y) + min(max(0, int(trunc(temp_10 * float(floatBitsToInt(fp_c3.data[149].y))))), floatBitsToInt(fp_c3.data[149].y) + -1)) * floatBitsToInt(fp_c3.data[148].w) + floatBitsToInt(fp_c3.data[148].z) << 2;
    temp_67 = temp_17.y * (temp_33 * fp_c9.data[(int(uint(temp_35) >> 4)) + 1].y);
    temp_68 = temp_17.x * (temp_33 * fp_c9.data[(int(uint(temp_35) >> 4)) + 1].x);
    temp_69 = temp_17.z * (temp_33 * fp_c9.data[(int(uint(temp_35) >> 4)) + 1].z);
    temp_70 = temp_12 != 0.0;
    temp_71 = fma(fma(clamp(0.0 + temp_67, 0.0, 1.0), 0.379999995, (-(temp_67))), 0.774999976, temp_67);
    temp_72 = fma(fma(clamp(temp_68 * 1.20000005, 0.0, 1.0), 0.379999995, (-(temp_68))), 0.774999976, temp_68);
    temp_73 = fma(fma(clamp(temp_69 * 0.800000012, 0.0, 1.0), 0.379999995, (-(temp_69))), 0.774999976, temp_69);
    temp_74 = fma(temp_73, 0.114399999, fma(temp_72, 0.298900008, temp_71 * 0.586600006));
    temp_75 = (-(clamp(temp_74 * 77.0238037, 0.0, 1.0))) + 1.0;
    temp_76 = clamp(fma(temp_74, 7.77405453, -6.77405453), 0.0, 1.0);
    temp_77 = temp_16.z * fp_c5.data[50].z;
    temp_78 = temp_12 < (-(temp_7)) && temp_70 || temp_13 > (-(temp_7)) && !temp_70;
    temp_79 = fma(temp_75, (-(temp_72)) + min(temp_68, temp_72 + 0.0149999997), temp_72);
    temp_80 = temp_16.y * 6.28318548 * 0.159154937;
    temp_81 = !temp_78 ? 0.0 : 1.0;
    temp_82 = clamp(max(max(0.0, temp_77), max(max(0.0, temp_16.x), fp_c6.data[55].y)) + fp_c6.data[55].w, 0.0, 1.0);
    temp_83 = fma(temp_75, (-(temp_73)) + min(temp_69, temp_73 + 0.0149999997), temp_73);
    temp_84 = temp_82 * ((-(temp_81)) + 1.0);
    temp_85 = fma(temp_75, (-(temp_71)) + min(temp_67, temp_71 + 0.0149999997), temp_71);
    temp_86 = clamp(fma(temp_84, 1.81818175, -0.818181753), 0.0, 1.0) * 0.5;
    temp_87 = fma(temp_86, temp_22 + (-(temp_38)), temp_38);
    temp_88 = fma(temp_39, fp_c3.data[11].z, fma(temp_38, fp_c3.data[11].x, temp_37 * fp_c3.data[11].y));
    temp_89 = temp_77 * fp_c6.data[55].z;
    temp_90 = fma(temp_86, temp_21 + (-(temp_37)), temp_37);
    temp_91 = fma(temp_86, temp_23 + (-(temp_39)), temp_39);
    temp_92 = temp_89 * cos((temp_80 - roundEven(temp_80)) * 6.28318548);
    temp_93 = fma(temp_39, fp_c3.data[13].z, fma(temp_38, fp_c3.data[13].x, temp_37 * fp_c3.data[13].y));
    temp_94 = temp_89 * sin((temp_80 - roundEven(temp_80)) * 6.28318548);
    temp_95 = fma(temp_90, (-(fp_c3.data[0].y)), (-(temp_87 * (-(fp_c3.data[1].y)))));
    temp_96 = fma(temp_91, (-(fp_c3.data[1].y)), (-(temp_90 * (-(fp_c3.data[2].y)))));
    temp_97 = fma(temp_87, (-(fp_c3.data[2].y)), (-(temp_91 * (-(fp_c3.data[0].y)))));
    temp_98 = fma(fma(temp_91, temp_96, (-(temp_87 * temp_95))), temp_94, fma(temp_97, temp_92, temp_90));
    temp_99 = fma(fma(temp_90, temp_95, (-(temp_91 * temp_97))), temp_94, fma(temp_96, temp_92, temp_87));
    temp_100 = fma(fma(temp_87, temp_97, (-(temp_90 * temp_96))), temp_94, fma(temp_95, temp_92, temp_91));
    temp_101 = inversesqrt(fma(temp_7, temp_7, fma(temp_6, temp_6, temp_5 * temp_5)));
    temp_102 = temp_1 + fp_c4.data[4].x;
    temp_103 = temp_2 + fp_c4.data[4].z;
    temp_104 = inversesqrt(fma(temp_100, temp_100, fma(temp_99, temp_99, temp_98 * temp_98)));
    temp_105 = clamp(fma(max(temp_81, temp_82), 1.81818175, -0.818181753), 0.0, 1.0);
    temp_106 = temp_5 * temp_101;
    temp_107 = fma(clamp(0.0 + temp_84, 0.0, 1.0), (-(temp_36)) + fma(temp_36, 0.300000012, 0.100000001), temp_36);
    temp_108 = temp_6 * temp_101;
    temp_109 = temp_98 * temp_104;
    temp_110 = temp_99 * temp_104;
    temp_111 = temp_100 * temp_104;
    temp_112 = temp_7 * temp_101;
    temp_113 = fma(temp_105, (-(temp_68)) + fma(temp_76, (-(temp_79)) + max(temp_68, temp_79 + -0.100000001), temp_79), temp_68);
    temp_114 = fma(temp_105, (-(temp_67)) + fma(temp_76, (-(temp_85)) + max(temp_67, temp_85 + -0.100000001), temp_85), temp_67);
    temp_115 = fma(temp_105, (-(temp_69)) + fma(temp_76, (-(temp_83)) + max(temp_69, temp_83 + -0.100000001), temp_83), temp_69);
    temp_116 = fma(temp_112, temp_111, fma(temp_108, temp_110, temp_106 * temp_109)) + fma(temp_112, temp_111, fma(temp_108, temp_110, temp_106 * temp_109));
    temp_117 = fma(temp_109, (-(temp_116)), temp_106);
    temp_118 = fma(temp_110, (-(temp_116)), temp_108);
    temp_119 = fma(temp_112, fp_c3.data[13].z, fma(temp_108, fp_c3.data[13].x, temp_106 * fp_c3.data[13].y));
    temp_120 = fma(temp_112, fp_c3.data[11].z, fma(temp_108, fp_c3.data[11].x, temp_106 * fp_c3.data[11].y));
    temp_121 = fma(temp_112, fp_c3.data[12].z, fma(temp_108, fp_c3.data[12].x, temp_106 * fp_c3.data[12].y));
    temp_122 = fma(temp_111, (-(temp_116)), temp_112);
    temp_123 = fma(fma(clamp(((-(temp_7)) + (-(fp_c6.data[60].z))) * (1.0 / (fp_c6.data[60].w + (-(fp_c6.data[60].z)))), 0.0, 1.0), (-(temp_20)) + 1.0, temp_20), 0.75, 0.25);
    temp_124 = fma(temp_118, fp_c3.data[13].x, temp_117 * fp_c3.data[13].y);
    temp_125 = fma((-(temp_119)), temp_93, fma((-(temp_121)), temp_40, (-(temp_120 * temp_88))));
    temp_126 = fma(temp_122, fp_c3.data[11].z, fma(temp_118, fp_c3.data[11].x, temp_117 * fp_c3.data[11].y));
    temp_127 = fma(temp_122, fp_c3.data[12].z, fma(temp_118, fp_c3.data[12].x, temp_117 * fp_c3.data[12].y));
    temp_128 = fma(temp_122, fp_c3.data[13].z, temp_124);
    temp_129 = fma(temp_19, 0.800000012, 0.200000003) * (o2n_ao * temp_123);
    temp_130 = clamp(0.0 + temp_125, 0.0, 1.0);
    temp_131 = temp_107 * temp_107;
    temp_132 = clamp(fma(min(min((-(max((-(temp_18.x)) + 1.0, (-(temp_18.y)) + 1.0))) + 1.0, 1.0), 1.0), (-(clamp(fma(clamp(((-(temp_7)) + (-(fp_c6.data[61].x))) * fp_c6.data[61].y, 0.0, 1.0) * fp_c3.data[41].x, (-(temp_14)) + 1.0, ((-(temp_15)) + 1.0) * fp_c3.data[41].y), 0.0, 1.0))) + 1.0, fp_c7.data[0].z), 0.0, 1.0) * fp_c7.data[0].y;
    temp_133 = min(int(fp_s0.data[int(uint(temp_66) >> 2)]), floatBitsToInt(fp_c6.data[113].x)) + 1;
    temp_134 = floatBitsToInt(temp_124);
    temp_135 = floatBitsToInt(temp_100);
    if (!(temp_133 > 0))
    {
        temp_136 = 1.0;
        temp_137 = 0.0;
        temp_138 = 0.0;
        temp_139 = 0.0;
        temp_140 = 0.0;
        temp_141 = 0.0;
        temp_142 = 0.0;
    }
    else
    {
        temp_143 = 0;
        temp_144 = 0;
        temp_145 = 0;
        temp_146 = 0;
        temp_147 = 0.0;
        temp_148 = 0.0;
        temp_149 = 0.0;
        temp_150 = 0.0;
        temp_151 = 0.0;
        temp_152 = 0.0;
        temp_153 = 0.0;
        temp_154 = 0.0;
        temp_155 = 0.0;
        temp_156 = 0;
        temp_157 = 0.0;
        temp_158 = 0;
        temp_159 = 0.0;
        temp_160 = 0.0;
        temp_161 = 0;
        temp_162 = 0.0;
        temp_163 = 0.0;
        temp_164 = 0.0;
        temp_165 = 0.0;
        temp_166 = 0.0;
        temp_167 = 0.0;
        temp_168 = 0.0;
        temp_169 = 0.0;
        temp_170 = 0.0;
        temp_171 = 0.0;
        temp_172 = 1.0;
        do
        {
            temp_173 = temp_143;
            temp_174 = temp_144;
            temp_175 = temp_145;
            temp_176 = temp_146;
            temp_177 = temp_147;
            temp_178 = temp_148;
            temp_179 = temp_149;
            temp_180 = temp_150;
            temp_181 = temp_151;
            temp_182 = temp_152;
            temp_183 = temp_153;
            temp_184 = temp_154;
            temp_185 = temp_155;
            temp_186 = temp_134;
            temp_187 = temp_135;
            temp_188 = temp_156;
            temp_189 = temp_157;
            temp_190 = temp_158;
            temp_191 = temp_159;
            temp_192 = temp_160;
            temp_193 = temp_161;
            temp_194 = temp_162;
            temp_195 = temp_163;
            temp_196 = temp_164;
            temp_197 = temp_165;
            temp_198 = temp_166;
            temp_199 = temp_167;
            temp_200 = temp_168;
            temp_201 = temp_169;
            temp_202 = temp_170;
            temp_203 = temp_171;
            temp_204 = floatBitsToInt(temp_172);
            temp_205 = temp_173 != 0;
            temp_206 = temp_179;
            temp_207 = temp_180;
            temp_208 = temp_181;
            temp_209 = temp_182;
            temp_210 = temp_183;
            temp_211 = temp_184;
            temp_212 = temp_185;
            temp_213 = temp_186;
            temp_214 = temp_187;
            temp_215 = intBitsToFloat(temp_188);
            temp_216 = temp_189;
            temp_217 = intBitsToFloat(temp_190);
            temp_218 = temp_191;
            temp_219 = temp_192;
            temp_220 = intBitsToFloat(temp_193);
            temp_221 = temp_194;
            temp_222 = temp_195;
            temp_223 = temp_196;
            temp_224 = temp_197;
            temp_225 = intBitsToFloat(temp_174);
            temp_226 = intBitsToFloat(temp_175);
            temp_227 = temp_204;
            temp_228 = temp_198;
            temp_229 = temp_199;
            temp_230 = temp_200;
            temp_231 = temp_201;
            temp_232 = temp_202;
            temp_233 = temp_203;
            if (!temp_205)
            {
                temp_234 = (-(temp_121)) + (-(fp_c6.data[23].y));
                temp_235 = (-(temp_120)) + (-(fp_c6.data[23].x));
                temp_236 = (-(temp_119)) + (-(fp_c6.data[23].z));
                temp_237 = inversesqrt(fma(temp_236, temp_236, fma(temp_235, temp_235, temp_234 * temp_234)));
                temp_238 = temp_234 * temp_237;
                temp_239 = temp_235 * temp_237;
                temp_240 = temp_236 * temp_237;
                temp_241 = fma(temp_93, (-(fp_c6.data[23].z)), fma(temp_88, (-(fp_c6.data[23].x)), temp_40 * (-(fp_c6.data[23].y))));
                temp_242 = intBitsToFloat(temp_176);
                temp_206 = temp_132;
                temp_207 = 1.0;
                temp_208 = temp_130;
                temp_209 = clamp(0.0 + temp_241, 0.0, 1.0);
                temp_210 = clamp(fma(temp_240, (-(fp_c6.data[23].z)), fma(temp_239, (-(fp_c6.data[23].x)), temp_238 * (-(fp_c6.data[23].y)))), 0.0, 1.0);
                temp_211 = 1.0;
                temp_212 = temp_63;
                temp_243 = 1;
                temp_223 = clamp(fma(temp_93, temp_240, fma(temp_88, temp_239, temp_40 * temp_238)), 0.0, 1.0);
                temp_224 = temp_241;
                temp_225 = temp_64;
                temp_226 = temp_65;
                temp_244 = intBitsToFloat(temp_174);
                temp_245 = intBitsToFloat(temp_175);
            }
            else
            {
                temp_246 = uintBitsToFloat(fp_s0.data[int(uint(int(fp_s0.data[int(uint(temp_66 + 4) >> 2)]) + 0x3FFFFFFF + temp_173 + floatBitsToInt(fp_c3.data[149].x) << 2) >> 2)]);
                temp_247 = uintBitsToFloat(fp_s1.data[int(uint(floatBitsToInt(temp_246) * 96 + 16) >> 2)]);
                if (!(floatBitsToInt(temp_247) != 5))
                {
                    temp_242 = intBitsToFloat(temp_176);
                    temp_243 = 0;
                    temp_225 = temp_178;
                    temp_226 = temp_177;
                    temp_244 = intBitsToFloat(temp_174);
                    temp_245 = intBitsToFloat(temp_175);
                }
                else
                {
                    temp_248 = floatBitsToInt(temp_246) * 96 + 32;
                    temp_249 = temp_248 + 16;
                    temp_250 = temp_248 + 32;
                    temp_251 = temp_248 + 48;
                    temp_252 = uintBitsToFloat(fp_s1.data[int(uint(temp_248 + 64 + 4) >> 2)]);
                    temp_253 = uintBitsToFloat(fp_s1.data[int(uint(temp_248) >> 2)]);
                    temp_254 = uintBitsToFloat(fp_s1.data[int(uint(temp_248 + 4) >> 2)]);
                    temp_255 = uintBitsToFloat(fp_s1.data[int(uint(temp_248 + 8) >> 2)]);
                    temp_256 = uintBitsToFloat(fp_s1.data[int(uint(temp_248 + 12) >> 2)]);
                    temp_257 = uintBitsToFloat(fp_s1.data[int(uint(temp_249) >> 2)]);
                    temp_258 = uintBitsToFloat(fp_s1.data[int(uint(temp_249 + 4) >> 2)]);
                    temp_259 = uintBitsToFloat(fp_s1.data[int(uint(temp_249 + 8) >> 2)]);
                    temp_260 = uintBitsToFloat(fp_s1.data[int(uint(temp_249 + 12) >> 2)]);
                    temp_261 = uintBitsToFloat(fp_s1.data[int(uint(temp_250) >> 2)]);
                    temp_262 = uintBitsToFloat(fp_s1.data[int(uint(temp_250 + 4) >> 2)]);
                    temp_263 = uintBitsToFloat(fp_s1.data[int(uint(temp_250 + 8) >> 2)]);
                    temp_264 = uintBitsToFloat(fp_s1.data[int(uint(temp_250 + 12) >> 2)]);
                    temp_265 = uintBitsToFloat(fp_s1.data[int(uint(temp_251 + 12) >> 2)]);
                    temp_266 = temp_260;
                    temp_267 = temp_264;
                    temp_268 = temp_265;
                    temp_242 = temp_255;
                    temp_214 = floatBitsToInt(temp_265);
                    temp_244 = temp_253;
                    temp_245 = temp_254;
                    if (!(floatBitsToInt(temp_247) != 0))
                    {
                        temp_269 = temp_32 + (-(temp_258));
                        temp_270 = temp_102 + (-(temp_257));
                        temp_271 = temp_103 + (-(temp_259));
                        temp_272 = fma(temp_271, temp_271, fma(temp_270, temp_270, temp_269 * temp_269));
                        temp_273 = temp_269 * inversesqrt(temp_272);
                        temp_274 = temp_270 * inversesqrt(temp_272);
                        temp_275 = temp_271 * inversesqrt(temp_272);
                        temp_276 = (-(temp_121)) + (-(temp_273));
                        temp_277 = (-(temp_120)) + (-(temp_274));
                        temp_278 = (-(temp_119)) + (-(temp_275));
                        temp_279 = inversesqrt(fma(temp_278, temp_278, fma(temp_277, temp_277, temp_276 * temp_276)));
                        temp_280 = temp_256 * sqrt(temp_272) * (temp_256 * sqrt(temp_272));
                        temp_281 = temp_276 * temp_279;
                        temp_282 = temp_277 * temp_279;
                        temp_283 = temp_278 * temp_279;
                        temp_284 = fma(temp_93, (-(temp_275)), fma(temp_88, (-(temp_274)), temp_40 * (-(temp_273))));
                        temp_285 = clamp(fma((-(temp_280)), temp_280, 1.0), 0.0, 1.0) * clamp(fma((-(temp_280)), temp_280, 1.0), 0.0, 1.0) * (1.0 / fma(temp_263, temp_272, fma(temp_262, sqrt(temp_272), temp_261)));
                        temp_286 = clamp(fma((-(temp_275)), temp_283, fma((-(temp_274)), temp_282, temp_273 * (-(temp_281)))), 0.0, 1.0);
                        temp_287 = clamp(fma(temp_93, temp_283, fma(temp_88, temp_282, temp_40 * temp_281)), 0.0, 1.0);
                        temp_288 = clamp(0.0 + temp_284, 0.0, 1.0);
                        temp_206 = 1.0;
                        temp_207 = temp_285;
                        temp_208 = temp_130;
                        temp_209 = temp_288;
                        temp_210 = temp_286;
                        temp_211 = temp_285;
                        temp_212 = temp_255;
                        temp_213 = floatBitsToInt(temp_279);
                        temp_215 = temp_288;
                        temp_216 = 1.0;
                        temp_217 = temp_284;
                        temp_218 = temp_285;
                        temp_219 = temp_130;
                        temp_220 = temp_287;
                        temp_221 = temp_286;
                        temp_222 = temp_285;
                        temp_243 = 1;
                        temp_223 = temp_287;
                        temp_224 = temp_284;
                        temp_225 = temp_253;
                        temp_226 = temp_254;
                    }
                    else if (!(floatBitsToInt(temp_247) != 1))
                    {
                        temp_289 = temp_32 + (-(temp_258));
                        temp_290 = temp_102 + (-(temp_257));
                        temp_291 = temp_103 + (-(temp_259));
                        temp_292 = fma(temp_291, temp_291, fma(temp_290, temp_290, temp_289 * temp_289));
                        temp_293 = temp_289 * inversesqrt(temp_292);
                        temp_294 = temp_290 * inversesqrt(temp_292);
                        temp_295 = (-(temp_121)) + (-(temp_293));
                        temp_296 = temp_291 * inversesqrt(temp_292);
                        temp_297 = (-(temp_120)) + (-(temp_294));
                        temp_298 = clamp(sqrt(temp_292) * (1.0 / temp_252), 0.0, 1.0);
                        temp_299 = fma(uintBitsToFloat(fp_s1.data[int(uint(temp_251 + 8) >> 2)]), temp_296, fma(uintBitsToFloat(fp_s1.data[int(uint(temp_251) >> 2)]), temp_294, uintBitsToFloat(fp_s1.data[int(uint(temp_251 + 4) >> 2)]) * temp_293));
                        temp_300 = (-(temp_119)) + (-(temp_296));
                        temp_301 = !(temp_299 < temp_264);
                        temp_302 = inversesqrt(fma(temp_300, temp_300, fma(temp_297, temp_297, temp_295 * temp_295)));
                        temp_303 = inversesqrt(temp_292);
                        temp_304 = temp_299;
                        if (!temp_301)
                        {
                            temp_303 = 0.0;
                        }
                        temp_305 = temp_303;
                        temp_306 = temp_305;
                        temp_307 = temp_305;
                        if (!(!temp_301))
                        {
                            temp_308 = !(temp_260 < temp_299);
                            if (temp_308)
                            {
                                temp_266 = temp_260 + (-(temp_264));
                                temp_267 = (-(temp_264)) + temp_299;
                            }
                            temp_309 = temp_266;
                            temp_310 = temp_267;
                            temp_311 = temp_305;
                            temp_312 = temp_310;
                            if (temp_308)
                            {
                                temp_311 = 1.0 / temp_309;
                            }
                            temp_313 = temp_311;
                            if (temp_308)
                            {
                                temp_306 = temp_313;
                            }
                            temp_314 = temp_306;
                            temp_315 = temp_314;
                            if (temp_308)
                            {
                                temp_312 = clamp(temp_310 * temp_314, 0.0, 1.0);
                            }
                            temp_316 = temp_312;
                            if (!temp_308)
                            {
                                temp_315 = 1.0;
                            }
                            temp_317 = temp_315;
                            temp_318 = temp_299;
                            temp_319 = temp_317;
                            if (temp_308)
                            {
                                temp_318 = log2(abs(temp_316));
                            }
                            temp_320 = temp_318;
                            if (temp_308)
                            {
                                temp_304 = temp_320;
                            }
                            temp_321 = temp_304;
                            if (temp_308)
                            {
                                temp_268 = temp_265 * temp_321;
                            }
                            temp_322 = temp_268;
                            temp_323 = temp_317;
                            if (temp_308)
                            {
                                temp_323 = exp2(temp_322);
                            }
                            temp_324 = temp_323;
                            if (temp_308)
                            {
                                temp_319 = temp_324;
                            }
                            temp_325 = temp_319;
                            temp_307 = temp_325;
                        }
                        temp_326 = temp_307;
                        temp_327 = temp_298 * temp_298;
                        temp_328 = temp_326 > 0.0;
                        temp_329 = temp_295 * temp_302;
                        temp_330 = temp_297 * temp_302;
                        temp_331 = temp_300 * temp_302;
                        temp_332 = clamp(fma(temp_93, temp_331, fma(temp_88, temp_330, temp_40 * temp_329)), 0.0, 1.0);
                        temp_333 = fma(temp_93, (-(temp_296)), fma(temp_88, (-(temp_294)), temp_40 * (-(temp_293))));
                        temp_334 = clamp(fma((-(temp_296)), temp_331, fma((-(temp_294)), temp_330, temp_293 * (-(temp_329)))), 0.0, 1.0);
                        temp_335 = temp_252 != 0.0 ? floatBitsToInt(temp_327 * (temp_327 * temp_327) * fma(temp_298, -6.0, 7.0)) : 0x3F800000;
                        temp_336 = temp_329;
                        temp_212 = temp_255;
                        temp_213 = floatBitsToInt(temp_331);
                        temp_214 = temp_335;
                        temp_217 = temp_333;
                        temp_220 = temp_332;
                        temp_221 = temp_334;
                        temp_225 = temp_253;
                        temp_226 = temp_254;
                        if (!temp_328)
                        {
                            temp_336 = 0.0;
                        }
                        temp_337 = temp_336;
                        temp_338 = temp_337;
                        if (!(!temp_328))
                        {
                            temp_339 = temp_256 * sqrt(temp_292) * (temp_256 * sqrt(temp_292));
                            temp_338 = clamp(fma((-(temp_339)), temp_339, 1.0), 0.0, 1.0) * clamp(fma((-(temp_339)), temp_339, 1.0), 0.0, 1.0) * (1.0 / fma(temp_263, temp_292, fma(temp_262, sqrt(temp_292), temp_261))) * temp_326;
                        }
                        temp_340 = temp_338;
                        temp_341 = intBitsToFloat(temp_335) * temp_340;
                        temp_342 = clamp(0.0 + temp_333, 0.0, 1.0);
                        temp_206 = 1.0;
                        temp_207 = temp_341;
                        temp_208 = temp_130;
                        temp_209 = temp_342;
                        temp_210 = temp_334;
                        temp_211 = temp_341;
                        temp_215 = temp_342;
                        temp_216 = 1.0;
                        temp_218 = temp_341;
                        temp_219 = temp_130;
                        temp_222 = temp_341;
                        temp_243 = 1;
                        temp_223 = temp_332;
                        temp_224 = temp_333;
                    }
                    else if (!(floatBitsToInt(temp_247) != 2))
                    {
                        temp_343 = temp_32 + (-(temp_258));
                        temp_344 = temp_102 + (-(temp_257));
                        temp_345 = temp_103 + (-(temp_259));
                        temp_346 = temp_125 * 2.0;
                        temp_347 = fma(temp_88, temp_346, temp_120);
                        temp_348 = fma(temp_40, temp_346, temp_121);
                        temp_349 = fma(temp_93, temp_346, temp_119);
                        temp_350 = fma(temp_345, temp_345, fma(temp_344, temp_344, temp_343 * temp_343));
                        temp_351 = temp_344 * inversesqrt(temp_350);
                        temp_352 = temp_343 * inversesqrt(temp_350);
                        temp_353 = temp_345 * inversesqrt(temp_350);
                        temp_354 = sqrt(temp_350) * temp_351;
                        temp_355 = sqrt(temp_350) * temp_352;
                        temp_356 = sqrt(temp_350) * temp_353;
                        temp_357 = temp_256 * sqrt(temp_350) * (temp_256 * sqrt(temp_350));
                        temp_358 = fma((-(temp_356)), temp_349, fma((-(temp_355)), temp_348, (-(temp_354 * temp_347))));
                        temp_359 = fma(temp_348, temp_358, temp_355);
                        temp_360 = fma(temp_347, temp_358, temp_354);
                        temp_361 = fma(temp_349, temp_358, temp_356);
                        temp_362 = clamp(0.0 + 1.0 / (temp_260 * sqrt(fma(temp_361, temp_361, fma(temp_360, temp_360, temp_359 * temp_359)))), 0.0, 1.0);
                        temp_363 = fma(temp_359, temp_362, (-(temp_355)));
                        temp_364 = fma(temp_360, temp_362, (-(temp_354)));
                        temp_365 = fma(temp_361, temp_362, (-(temp_356)));
                        temp_366 = temp_260 * sqrt(temp_350);
                        temp_367 = fma(temp_93, (-(temp_353)), fma(temp_88, (-(temp_351)), temp_40 * (-(temp_352))));
                        temp_368 = inversesqrt(fma(temp_365, temp_365, fma(temp_364, temp_364, temp_363 * temp_363)));
                        temp_369 = 1.0 / (max(temp_366, 1.0) * max(temp_366, 1.0));
                        temp_370 = temp_363 * temp_368;
                        temp_371 = temp_364 * temp_368;
                        temp_372 = temp_365 * temp_368;
                        temp_373 = (-(temp_121)) + temp_370;
                        temp_374 = (-(temp_120)) + temp_371;
                        temp_375 = (-(temp_119)) + temp_372;
                        temp_376 = clamp(fma((-(temp_357)), temp_357, 1.0), 0.0, 1.0) * clamp(fma((-(temp_357)), temp_357, 1.0), 0.0, 1.0) * temp_369;
                        temp_377 = clamp(fma(temp_93, temp_372, fma(temp_88, temp_371, temp_40 * temp_370)), 0.0, 1.0);
                        temp_378 = inversesqrt(fma(temp_375, temp_375, fma(temp_374, temp_374, temp_373 * temp_373)));
                        temp_379 = temp_131 * (1.0 / clamp(fma(1.0 / temp_366, 0.333333343, temp_131), 0.0, 1.0)) * (temp_131 * (1.0 / clamp(fma(1.0 / temp_366, 0.333333343, temp_131), 0.0, 1.0))) * temp_376;
                        temp_380 = temp_373 * temp_378;
                        temp_381 = temp_374 * temp_378;
                        temp_382 = temp_375 * temp_378;
                        temp_383 = fma(temp_88, temp_381, temp_40 * temp_380);
                        temp_384 = clamp(fma(temp_372, temp_382, fma(temp_371, temp_381, temp_370 * temp_380)), 0.0, 1.0);
                        temp_385 = clamp(fma(temp_93, temp_382, temp_383), 0.0, 1.0);
                        temp_206 = 1.0;
                        temp_207 = temp_376;
                        temp_208 = temp_130;
                        temp_209 = temp_377;
                        temp_210 = temp_384;
                        temp_211 = temp_379;
                        temp_212 = temp_255;
                        temp_213 = floatBitsToInt(temp_369);
                        temp_214 = floatBitsToInt(temp_383);
                        temp_215 = temp_377;
                        temp_216 = 1.0;
                        temp_217 = temp_367;
                        temp_218 = temp_376;
                        temp_219 = temp_130;
                        temp_220 = temp_385;
                        temp_221 = temp_384;
                        temp_222 = temp_379;
                        temp_243 = 1;
                        temp_223 = temp_385;
                        temp_224 = temp_367;
                        temp_225 = temp_253;
                        temp_226 = temp_254;
                    }
                    else
                    {
                        temp_386 = int(min(uint(floatBitsToInt(temp_247) + -100), 4u)) << 2;
                        temp_387 = uint(temp_386) >> 2;
                        temp_388 = fp_c1.data[int(temp_387 >> 2)][int(temp_387) & 3];
                        temp_213 = temp_386;
                        if (!(floatBitsToInt(temp_388) == 0x2EA0))
                        {
                            temp_389 = floatBitsToInt(temp_388) == 0x34E0;
                            if (!temp_389)
                            {
                                temp_390 = true;
                            }
                        }
                        if (!temp_389)
                        {
                            if (!temp_390)
                            {
                                temp_391 = temp_32 + (-(temp_258));
                                temp_392 = temp_102 + (-(temp_257));
                                temp_393 = temp_103 + (-(temp_259));
                                temp_394 = temp_125 * 2.0;
                                temp_395 = fma(temp_88, temp_394, temp_120);
                                temp_396 = fma(temp_40, temp_394, temp_121);
                                temp_397 = fma(temp_93, temp_394, temp_119);
                                temp_398 = fma(temp_393, temp_393, fma(temp_392, temp_392, temp_391 * temp_391));
                                temp_399 = temp_392 * inversesqrt(temp_398);
                                temp_400 = temp_391 * inversesqrt(temp_398);
                                temp_401 = temp_393 * inversesqrt(temp_398);
                                temp_402 = sqrt(temp_398) * temp_399;
                                temp_403 = sqrt(temp_398) * temp_400;
                                temp_404 = sqrt(temp_398) * temp_401;
                                temp_405 = fma((-(temp_404)), temp_397, fma((-(temp_403)), temp_396, (-(temp_402 * temp_395))));
                                temp_406 = fma(temp_396, temp_405, temp_403);
                                temp_407 = fma(temp_395, temp_405, temp_402);
                                temp_408 = fma(temp_397, temp_405, temp_404);
                                temp_409 = 1.0 / fma(max((-(temp_252)) + sqrt(temp_398), 0.00100000005), max((-(temp_252)) + sqrt(temp_398), 0.00100000005), 1.0);
                                temp_410 = clamp(0.0 + 1.0 / (temp_260 * sqrt(fma(temp_408, temp_408, fma(temp_407, temp_407, temp_406 * temp_406)))), 0.0, 1.0);
                                temp_411 = fma(temp_406, temp_410, (-(temp_403)));
                                temp_412 = fma(temp_407, temp_410, (-(temp_402)));
                                temp_413 = fma(temp_408, temp_410, (-(temp_404)));
                                temp_414 = fma(temp_88, (-(temp_399)), temp_40 * (-(temp_400)));
                                temp_415 = temp_256 * sqrt(temp_398) * (temp_256 * sqrt(temp_398));
                                temp_416 = fma(temp_93, (-(temp_401)), temp_414);
                                temp_417 = clamp(fma((-(temp_415)), temp_415, 1.0), 0.0, 1.0) * clamp(fma((-(temp_415)), temp_415, 1.0), 0.0, 1.0);
                                temp_418 = inversesqrt(fma(temp_413, temp_413, fma(temp_412, temp_412, temp_411 * temp_411)));
                                temp_419 = temp_411 * temp_418;
                                temp_420 = temp_412 * temp_418;
                                temp_421 = temp_413 * temp_418;
                                temp_422 = (-(temp_121)) + temp_419;
                                temp_423 = (-(temp_120)) + temp_420;
                                temp_424 = (-(temp_119)) + temp_421;
                                temp_425 = temp_417 * temp_409;
                                temp_426 = clamp(fma(temp_93, temp_421, fma(temp_88, temp_420, temp_40 * temp_419)), 0.0, 1.0);
                                temp_427 = inversesqrt(fma(temp_424, temp_424, fma(temp_423, temp_423, temp_422 * temp_422)));
                                temp_428 = temp_417 * (temp_131 * (1.0 / clamp(fma(1.0 / (temp_260 * sqrt(temp_398)), 0.333333343, temp_131), 0.0, 1.0)) * (temp_131 * (1.0 / clamp(fma(1.0 / (temp_260 * sqrt(temp_398)), 0.333333343, temp_131), 0.0, 1.0))) * (fma(clamp(fma(temp_107, 2.12765956, -0.0638297871), 0.0, 1.0), 0.670000017, 0.0299999993) * temp_409));
                                temp_429 = temp_422 * temp_427;
                                temp_430 = temp_423 * temp_427;
                                temp_431 = temp_424 * temp_427;
                                temp_432 = clamp(fma(temp_421, temp_431, fma(temp_420, temp_430, temp_419 * temp_429)), 0.0, 1.0);
                                temp_433 = clamp(fma(temp_93, temp_431, fma(temp_88, temp_430, temp_40 * temp_429)), 0.0, 1.0);
                                temp_206 = 1.0;
                                temp_207 = temp_425;
                                temp_208 = temp_130;
                                temp_209 = temp_426;
                                temp_210 = temp_432;
                                temp_211 = temp_428;
                                temp_212 = temp_255;
                                temp_213 = 0x40082B93;
                                temp_214 = floatBitsToInt(temp_414);
                                temp_215 = temp_426;
                                temp_216 = 1.0;
                                temp_217 = temp_416;
                                temp_218 = temp_425;
                                temp_219 = temp_130;
                                temp_220 = temp_433;
                                temp_221 = temp_432;
                                temp_222 = temp_428;
                                temp_243 = 1;
                                temp_223 = temp_433;
                                temp_224 = temp_416;
                                temp_225 = temp_253;
                                temp_226 = temp_254;
                            }
                        }
                        if (false || temp_390 || temp_389)
                        {
                            if (!temp_390 || temp_389)
                            {
                                temp_389 = false;
                                temp_434 = fma(temp_102, -0.0 + unpackHalf2x16(floatBitsToUint(temp_255)).x, temp_32 * (-0.0 + unpackHalf2x16(floatBitsToUint(temp_255)).y));
                                temp_435 = abs(-0.0 + unpackHalf2x16(floatBitsToUint(temp_256)).y + fma(temp_103, -0.0 + unpackHalf2x16(floatBitsToUint(temp_256)).x, temp_434)) * 2.0;
                                temp_436 = abs(-0.0 + unpackHalf2x16(floatBitsToUint(temp_254)).y + fma(temp_103, -0.0 + unpackHalf2x16(floatBitsToUint(temp_254)).x, fma(temp_102, -0.0 + unpackHalf2x16(floatBitsToUint(temp_253)).x, temp_32 * (-0.0 + unpackHalf2x16(floatBitsToUint(temp_253)).y)))) * 2.0;
                                temp_437 = abs(-0.0 + unpackHalf2x16(floatBitsToUint(temp_258)).y + fma(temp_103, -0.0 + unpackHalf2x16(floatBitsToUint(temp_258)).x, fma(temp_102, -0.0 + unpackHalf2x16(floatBitsToUint(temp_257)).x, temp_32 * (-0.0 + unpackHalf2x16(floatBitsToUint(temp_257)).y)))) * 2.0;
                                temp_213 = floatBitsToInt(temp_434);
                            }
                            if (!(temp_436 <= 1.0 && !(!(temp_435 <= 1.0)) && temp_437 <= 1.0) && !temp_390)
                            {
                                temp_242 = 0.0;
                                temp_206 = 0.0;
                                temp_207 = 0.0;
                                temp_208 = 0.0;
                                temp_209 = 0.0;
                                temp_210 = 0.0;
                                temp_211 = 0.0;
                                temp_212 = 0.0;
                                temp_215 = 0.0;
                                temp_216 = 0.0;
                                temp_217 = 0.0;
                                temp_218 = 0.0;
                                temp_219 = 0.0;
                                temp_220 = 0.0;
                                temp_221 = 0.0;
                                temp_222 = 0.0;
                                temp_243 = 0;
                                temp_223 = 0.0;
                                temp_224 = 0.0;
                                temp_225 = 0.0;
                                temp_226 = 0.0;
                                temp_244 = 0.0;
                                temp_245 = 0.0;
                            }
                            else
                            {
                                if (!temp_390)
                                {
                                    temp_438 = float(floatBitsToInt(temp_259) & 255);
                                    temp_439 = float(int(floatBitsToUint(temp_259) >> 8) & 255);
                                    temp_440 = float(int(floatBitsToUint(temp_259) >> 16) & 255);
                                    temp_242 = 0.0;
                                    temp_206 = 0.0;
                                    temp_207 = 0.0;
                                    temp_208 = 0.0;
                                    temp_209 = 0.0;
                                    temp_210 = 0.0;
                                    temp_211 = 0.0;
                                    temp_212 = 0.0;
                                    temp_215 = 0.0;
                                    temp_216 = 0.0;
                                    temp_217 = 0.0;
                                    temp_218 = 0.0;
                                    temp_219 = 0.0;
                                    temp_220 = 0.0;
                                    temp_221 = 0.0;
                                    temp_222 = 0.0;
                                    temp_243 = 0;
                                    temp_223 = 0.0;
                                    temp_224 = 0.0;
                                    temp_225 = 0.0;
                                    temp_226 = 0.0;
                                    temp_244 = 0.0;
                                    temp_245 = 0.0;
                                    temp_227 = floatBitsToInt(fma(clamp(0.0 + sqrt(fma(clamp(fma(temp_440, -0.00392156886, temp_437) * (1.0 / (((-(temp_440)) + float(int(floatBitsToUint(temp_260) >> 16) & 255)) * 0.00392156886)), 0.0, 1.0), clamp(fma(temp_440, -0.00392156886, temp_437) * (1.0 / (((-(temp_440)) + float(int(floatBitsToUint(temp_260) >> 16) & 255)) * 0.00392156886)), 0.0, 1.0), fma(clamp(fma(temp_438, -0.00392156886, temp_436) * (1.0 / (((-(temp_438)) + float(floatBitsToInt(temp_260) & 255)) * 0.00392156886)), 0.0, 1.0), clamp(fma(temp_438, -0.00392156886, temp_436) * (1.0 / (((-(temp_438)) + float(floatBitsToInt(temp_260) & 255)) * 0.00392156886)), 0.0, 1.0), clamp(fma(temp_439, -0.00392156886, temp_435) * (1.0 / (((-(temp_439)) + float(int(floatBitsToUint(temp_260) >> 8) & 255)) * 0.00392156886)), 0.0, 1.0) * clamp(fma(temp_439, -0.00392156886, temp_435) * (1.0 / (((-(temp_439)) + float(int(floatBitsToUint(temp_260) >> 8) & 255)) * 0.00392156886)), 0.0, 1.0)))), 0.0, 1.0), (-(temp_261)) + 1.0, temp_261));
                                }
                                if (false || temp_390)
                                {
                                    temp_390 = false;
                                    if (!(!(floatBitsToInt(temp_247) != 103)))
                                    {
                                        temp_242 = intBitsToFloat(temp_176);
                                        temp_206 = temp_189;
                                        temp_207 = temp_191;
                                        temp_208 = temp_192;
                                        temp_209 = intBitsToFloat(temp_188);
                                        temp_210 = temp_194;
                                        temp_211 = temp_195;
                                        temp_212 = intBitsToFloat(temp_176);
                                        temp_243 = 0;
                                        temp_223 = intBitsToFloat(temp_193);
                                        temp_224 = intBitsToFloat(temp_190);
                                        temp_244 = intBitsToFloat(temp_174);
                                        temp_245 = intBitsToFloat(temp_175);
                                    }
                                    else
                                    {
                                        temp_441 = temp_32 + (-(temp_258));
                                        temp_442 = temp_102 + (-(temp_257));
                                        temp_443 = temp_103 + (-(temp_259));
                                        temp_444 = inversesqrt(fma(temp_443, temp_443, fma(temp_442, temp_442, temp_441 * temp_441)));
                                        temp_445 = clamp(fma(temp_263, temp_443, fma(temp_261, temp_442, temp_262 * temp_441)) * (1.0 / temp_264), 0.0, 1.0);
                                        temp_446 = (-(temp_102)) + fma(temp_261, temp_445, temp_257);
                                        temp_447 = temp_441 * temp_444;
                                        temp_448 = temp_442 * temp_444;
                                        temp_449 = temp_443 * temp_444;
                                        temp_450 = (-(temp_32)) + fma(temp_262, temp_445, temp_258);
                                        temp_451 = (-(temp_121)) + (-(temp_447));
                                        temp_452 = (-(temp_120)) + (-(temp_448));
                                        temp_453 = (-(temp_103)) + fma(temp_263, temp_445, temp_259);
                                        temp_454 = (-(temp_119)) + (-(temp_449));
                                        temp_455 = clamp(fma(temp_93, (-(temp_449)), fma(temp_88, (-(temp_448)), temp_40 * (-(temp_447)))), 0.0, 1.0);
                                        temp_456 = inversesqrt(fma(temp_454, temp_454, fma(temp_452, temp_452, temp_451 * temp_451)));
                                        temp_457 = max(fma(temp_453, temp_453, fma(temp_446, temp_446, temp_450 * temp_450)), 9.99999975E-05);
                                        temp_458 = temp_451 * temp_456;
                                        temp_459 = temp_452 * temp_456;
                                        temp_460 = temp_454 * temp_456;
                                        temp_461 = clamp(fma((-(temp_449)), temp_460, fma((-(temp_448)), temp_459, temp_447 * (-(temp_458)))), 0.0, 1.0);
                                        temp_462 = temp_256 * sqrt(temp_457) * (temp_256 * sqrt(temp_457));
                                        temp_463 = fma(temp_88, temp_459, temp_40 * temp_458);
                                        temp_464 = clamp(fma(temp_93, temp_460, temp_463), 0.0, 1.0);
                                        temp_465 = inversesqrt(temp_457) * inversesqrt(temp_457) * (clamp(fma((-(temp_462)), temp_462, 1.0), 0.0, 1.0) * clamp(fma((-(temp_462)), temp_462, 1.0), 0.0, 1.0));
                                        temp_466 = fma(temp_93, temp_453 * inversesqrt(temp_457), fma(temp_88, temp_446 * inversesqrt(temp_457), temp_40 * (temp_450 * inversesqrt(temp_457))));
                                        temp_206 = 1.0;
                                        temp_207 = temp_465;
                                        temp_208 = temp_130;
                                        temp_209 = temp_455;
                                        temp_210 = temp_461;
                                        temp_211 = 0.0;
                                        temp_212 = temp_255;
                                        temp_213 = floatBitsToInt(temp_456);
                                        temp_214 = floatBitsToInt(temp_463);
                                        temp_215 = temp_455;
                                        temp_216 = 1.0;
                                        temp_217 = temp_466;
                                        temp_218 = temp_465;
                                        temp_219 = temp_130;
                                        temp_220 = temp_464;
                                        temp_221 = temp_461;
                                        temp_222 = 0.0;
                                        temp_243 = 1;
                                        temp_223 = temp_464;
                                        temp_224 = temp_466;
                                        temp_225 = temp_253;
                                        temp_226 = temp_254;
                                    }
                                }
                            }
                        }
                    }
                }
            }
            temp_467 = floatBitsToInt(temp_242);
            temp_468 = temp_206;
            temp_469 = temp_207;
            temp_470 = temp_208;
            temp_471 = temp_209;
            temp_472 = temp_210;
            temp_473 = temp_211;
            temp_474 = temp_212;
            temp_475 = temp_213;
            temp_476 = temp_214;
            temp_477 = floatBitsToInt(temp_215);
            temp_478 = temp_216;
            temp_479 = floatBitsToInt(temp_217);
            temp_480 = temp_218;
            temp_481 = temp_219;
            temp_482 = floatBitsToInt(temp_220);
            temp_483 = temp_221;
            temp_484 = temp_222;
            temp_485 = temp_243;
            temp_486 = temp_223;
            temp_487 = temp_224;
            temp_488 = temp_225;
            temp_489 = temp_226;
            temp_490 = floatBitsToInt(temp_244);
            temp_491 = floatBitsToInt(temp_245);
            temp_492 = temp_227;
            temp_149 = temp_468;
            temp_150 = temp_469;
            temp_151 = temp_470;
            temp_152 = temp_471;
            temp_153 = temp_472;
            temp_154 = temp_473;
            temp_155 = temp_474;
            temp_156 = temp_477;
            temp_157 = temp_478;
            temp_158 = temp_479;
            temp_159 = temp_480;
            temp_160 = temp_481;
            temp_161 = temp_482;
            temp_162 = temp_483;
            temp_163 = temp_484;
            temp_164 = temp_486;
            temp_165 = temp_487;
            temp_172 = intBitsToFloat(temp_492);
            temp_493 = temp_475;
            temp_494 = temp_476;
            temp_136 = intBitsToFloat(temp_492);
            if (!(!((temp_485 & 1) != 0)))
            {
                temp_495 = fma(temp_107, 0.5, 0.5) * fma(temp_107, 0.5, 0.5) * 0.5;
                temp_496 = (-(temp_495)) + 1.0;
                temp_497 = clamp(temp_487 + fp_c5.data[22].w, 0.0, 1.0);
                temp_498 = min(temp_497 * fma((-(temp_497)) + 1.0, fp_c5.data[23].x, temp_497), 1.0) * (1.0 / (1.0 + fp_c5.data[22].w));
                temp_499 = clamp(0.0 + temp_487, 0.0, 1.0);
                temp_500 = temp_205 ? temp_129 : 1.0;
                temp_501 = temp_114 * (temp_498 * clamp(temp_67 + temp_499, 0.0, 1.0));
                temp_502 = temp_500 * temp_469;
                temp_503 = temp_500 * temp_473;
                temp_504 = temp_468 * 0.318309873;
                temp_505 = temp_468 * (fma(exp2(fma(temp_472, -5.55472994, -6.98316002) * temp_472), 0.959999979, 0.0399999991) * (temp_131 * (1.0 / max(fma(fma(temp_131 * temp_131, temp_486, (-(temp_486))), temp_486, 1.0), 9.99999997E-07)) * (temp_131 * (1.0 / max(fma(fma(temp_131 * temp_131, temp_486, (-(temp_486))), temp_486, 1.0), 9.99999997E-07))) * 0.318309873 * max(0.0, 1.0 / fma(temp_496, temp_471, temp_495) * (1.0 / fma(temp_496, temp_470, temp_495)) * 0.25) * temp_471) * temp_503);
                temp_493 = floatBitsToInt(temp_501);
                temp_494 = floatBitsToInt(temp_503);
                temp_228 = fma(temp_113 * (temp_498 * clamp(temp_68 + temp_499, 0.0, 1.0)) * (temp_488 * temp_502), temp_504, temp_198);
                temp_229 = fma(temp_501 * (temp_489 * temp_502), temp_504, temp_199);
                temp_230 = fma(temp_115 * (temp_498 * clamp(temp_69 + temp_499, 0.0, 1.0)) * (temp_474 * temp_502), temp_504, temp_200);
                temp_231 = fma(temp_488, temp_505, temp_201);
                temp_232 = fma(temp_489, temp_505, temp_202);
                temp_233 = fma(temp_474, temp_505, temp_203);
            }
            temp_506 = temp_493;
            temp_507 = temp_494;
            temp_508 = temp_228;
            temp_509 = temp_229;
            temp_510 = temp_230;
            temp_511 = temp_231;
            temp_512 = temp_232;
            temp_513 = temp_233;
            temp_514 = temp_173 + 1;
            temp_143 = temp_514;
            temp_144 = temp_490;
            temp_145 = temp_491;
            temp_146 = temp_467;
            temp_147 = temp_489;
            temp_148 = temp_488;
            temp_134 = temp_506;
            temp_135 = temp_507;
            temp_166 = temp_508;
            temp_167 = temp_509;
            temp_168 = temp_510;
            temp_169 = temp_511;
            temp_170 = temp_512;
            temp_171 = temp_513;
            temp_137 = temp_511;
            temp_138 = temp_512;
            temp_139 = temp_513;
            temp_140 = temp_508;
            temp_141 = temp_509;
            temp_142 = temp_510;
            if (temp_514 >= temp_133)
            {
                temp_515 = true;
                if (temp_515)
                {
                    break;
                }
            }
        }
        while (true);
        temp_515 = false;
    }
    temp_516 = temp_136;
    temp_517 = temp_137;
    temp_518 = temp_138;
    temp_519 = temp_139;
    temp_520 = temp_140;
    temp_521 = temp_141;
    temp_522 = temp_142;
    temp_523 = 1.0 / max(abs(temp_128), max(abs(temp_126), abs(temp_127)));
    temp_524 = 1.0 / max(abs(temp_93), max(abs(temp_88), abs(temp_40)));
    temp_525 = textureLod(fp_t_tcb_2E, vec3(temp_126 * temp_523, temp_127 * temp_523, temp_128 * (-(temp_523))), temp_107 * fp_c6.data[97].x).xyzw;
    temp_526 = textureLod(fp_t_tcb_2E, vec3(temp_88 * temp_524, temp_40 * temp_524, temp_93 * (-(temp_524))), fp_c6.data[97].x).xyzw;
    temp_527 = ((-(temp_107)) + 1.0) * ((-(temp_107)) + 1.0) * (((-(temp_107)) + 1.0) * ((-(temp_107)) + 1.0));
    temp_528 = temp_129 * temp_516 * fp_c6.data[68].x;
    temp_529 = clamp(0.0 + min(temp_527 * fma(temp_527, 1.89499998, -0.168799996), fma(temp_130, fma(temp_130, fma(temp_130, -5.06899977, 8.40400028), -4.85300016), 0.9903)), 0.0, 1.0);
    temp_530 = o2n_ao * (temp_19 * temp_123);
    temp_531 = fma((-(temp_529)) + clamp(fma(temp_130, fma(temp_130, 0.193900004, fma(temp_527, 1.40400004, -0.522800028)), fma(temp_527, fma(temp_527, fma(temp_527, 2.66100001, -3.60299993), 1.699), 0.604499996)), 0.0, 1.0), 0.0399999991, temp_529) * (exp2(log2(abs(temp_525.w)) * fp_c3.data[64].y) * fp_c3.data[64].x);
    temp_532 = temp_530 * temp_531;
    temp_533 = exp2(log2(abs(temp_526.w)) * fp_c3.data[64].y) * fp_c3.data[64].x;
    temp_534 = temp_113 * (temp_526.x * temp_533);
    temp_535 = temp_530 * (((-(fp_c6.data[68].x)) + 1.0) * fp_c7.data[2].x);
    temp_536 = temp_525.y * temp_532 * fp_c7.data[2].y;
    temp_537 = temp_114 * (temp_526.y * temp_533);
    temp_538 = temp_525.x * temp_532 * fp_c7.data[2].y;
    temp_539 = temp_525.z * temp_531 * temp_530 * fp_c7.data[2].y;
    temp_540 = fma(temp_534, temp_535, temp_113 * fma(temp_45, temp_528, fma(temp_41, (-(fp_c6.data[74].x)) + fp_c6.data[73].x, fp_c6.data[74].x)));
    temp_541 = fma(temp_537, temp_535, temp_114 * fma(temp_47, temp_528, fma(temp_41, (-(fp_c6.data[74].y)) + fp_c6.data[73].y, fp_c6.data[74].y)));
    temp_542 = fma(temp_115 * (temp_526.z * temp_533), temp_535, temp_115 * fma(temp_46, temp_528, fma(temp_41, (-(fp_c6.data[74].z)) + fp_c6.data[73].z, fp_c6.data[74].z)));
    temp_543 = temp_534;
    temp_544 = temp_535;
    temp_545 = temp_537;
    temp_546 = temp_540;
    temp_547 = temp_541;
    temp_548 = temp_542;
    temp_549 = temp_517;
    temp_550 = temp_518;
    temp_551 = temp_519;
    if (!temp_78)
    {
        temp_543 = temp_536;
        temp_544 = temp_538;
        temp_545 = temp_539;
    }
    temp_552 = temp_543;
    temp_553 = temp_544;
    temp_554 = temp_545;
    temp_555 = temp_553;
    temp_556 = temp_552;
    temp_557 = temp_554;
    if (!(!temp_78))
    {
        temp_558 = texture(fp_t_tcb_22, vec3(fma(temp_102, fp_c6.data[75].w, fp_c6.data[75].x), fma(temp_32, fp_c6.data[75].w, fp_c6.data[75].y), fma(temp_103, fp_c6.data[75].w, fp_c6.data[75].z))).xyz;
        temp_559 = temp_51 << 5;
        temp_560 = temp_48 + 9.99999975E-05;
        temp_561 = !(temp_560 + (-(floor(temp_560))) >= 0.5) ? temp_49 : (-(temp_32)) + fp_c6.data[79].x;
        temp_562 = temp_49 * fp_c6.data[(int(uint(temp_559) >> 4)) + 46].y;
        temp_563 = exp2(temp_562 * (-(fp_c6.data[(int(uint(temp_559) >> 4)) + 45].x)));
        temp_564 = exp2(temp_562 * (-(fp_c6.data[(int(uint(temp_559) >> 4)) + 45].y)));
        temp_565 = exp2(temp_562 * (-(fp_c6.data[(int(uint(temp_559) >> 4)) + 45].z)));
        temp_566 = fma(floor(fma(temp_48, 2.0, 0.000199999995)), -0.5, temp_560) * 10.0 * (fma(fma(temp_46 * fp_c6.data[56].y, 0.114478, fma(temp_45 * fp_c6.data[56].y, 0.298911989, temp_47 * fp_c6.data[56].y * 0.586610973)) + -1.0, fp_c6.data[68].x, 1.0) * (clamp(fma(temp_23, fp_c3.data[12].z, fma(temp_22, fp_c3.data[12].x, temp_21 * fp_c3.data[12].y)) + 1.0, 0.0, 1.0) * (max(clamp(0.0 + (-(temp_561)), 0.0, 1.0), clamp(temp_561 * 2.0, 0.0, 1.0)) * ((-(clamp(temp_561 * 0.0476190485, 0.0, 1.0))) + 1.0) * fma(temp_132 + -1.0, fp_c6.data[76].w, 1.0))));
        temp_546 = temp_540 * temp_563;
        temp_547 = temp_541 * temp_564;
        temp_548 = temp_542 * temp_565;
        temp_549 = fma(temp_558.x * (temp_113 * fp_c6.data[76].x), temp_566, temp_517);
        temp_550 = fma(temp_558.y * (temp_114 * fp_c6.data[76].y), temp_566, temp_518);
        temp_551 = fma(temp_558.z * (temp_115 * fp_c6.data[76].z), temp_566, temp_519);
        temp_555 = temp_538 * temp_563;
        temp_556 = temp_536 * temp_564;
        temp_557 = temp_539 * temp_565;
    }
    temp_567 = temp_546;
    temp_568 = temp_547;
    temp_569 = temp_548;
    temp_570 = temp_549;
    temp_571 = temp_550;
    temp_572 = temp_551;
    temp_573 = temp_555;
    temp_574 = temp_556;
    temp_575 = temp_557;
    out_attr0.x = temp_520 + temp_567 + temp_570 + temp_573;
    out_attr0.y = temp_521 + temp_568 + temp_571 + temp_574;
    out_attr0.z = temp_522 + temp_569 + temp_572 + temp_575;
    out_attr0.w = fp_c5.data[26].w;
    return;
}
