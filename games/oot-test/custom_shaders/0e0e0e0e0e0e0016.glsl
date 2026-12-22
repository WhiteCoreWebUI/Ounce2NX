// Replacement for Zelda's pixel shader 01fb30494148820b, one of the Model shaders with
// two cluster loops (the water's, in the scene's pass 15, and a few other
// see-through surfaces). The first loop walks the cluster's list of shadowed
// lights and takes up to 69 shadow-map taps with implicit level of detail.
// The cluster grid is 32 x 18 cells of 22.5 x 22.5 pixels at 720x405, so half
// of its cell edges cut 2x2 quads in two, and where the two cells hold
// different lights the halves of such a quad leave the loop after different
// turns: the taps of the lanes still inside take their derivatives from lanes
// that left. Likely the bright outlines on the water, along cell edges around
// a light (Navi's), in rectangles, L and U shapes. Here every quad takes the
// cluster of its first lane (a light's cell edge moves by at most a pixel)
// and the taps read level 0 (the shadow maps are render targets of one
// level). The second loop (no taps) and everything else is the game's.
#version 450 core
#extension GL_ARB_gpu_shader_int64 : enable
#extension GL_ARB_bindless_texture : require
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

layout (binding = 1, std140) uniform _fp_c6
{
    precise vec4 data[4096];
} fp_c6;

layout (binding = 2, std140) uniform _fp_c3
{
    precise vec4 data[4096];
} fp_c3;

layout (binding = 3, std140) uniform _fp_c0
{
    precise vec4 data[4096];
} fp_c0;

layout (binding = 4, std140) uniform _fp_c1
{
    precise vec4 data[4096];
} fp_c1;

layout (binding = 5, std140) uniform _fp_c5
{
    precise vec4 data[4096];
} fp_c5;

layout (binding = 6, std140) uniform _fp_c4
{
    precise vec4 data[4096];
} fp_c4;

layout (binding = 7, std140) uniform _fp_c7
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

layout (binding = 2, std430) buffer _fp_s2
{
    uint data[];
} fp_s2;

layout (binding = 0) uniform sampler2D fp_t_tcb_A;
layout (binding = 1) uniform sampler2D fp_t_tcb_8;
layout (binding = 2) uniform sampler2D fp_t_tcb_10;
layout (binding = 3) uniform sampler2D fp_t_tcb_12;
layout (binding = 4) uniform sampler2D fp_t_tcb_30;
layout (binding = 5) uniform sampler2D fp_t_tcb_C;
layout (binding = 6) uniform sampler2D fp_t_tcb_2C;
layout (binding = 7) uniform sampler2D fp_t_tcb_2E;
layout (binding = 8) uniform sampler2DArrayShadow fp_t_tcb_22;
layout (binding = 9) uniform sampler2D fp_t_tcb_26;
layout (binding = 10) uniform sampler2D fp_t_tcb_24;
layout (binding = 11) uniform sampler3D fp_t_tcb_18;
layout (binding = 12) uniform samplerCube fp_t_tcb_28;
layout (binding = 13) uniform sampler2D fp_t_tcb_2A;
layout (binding = 14) uniform sampler3D fp_t_tcb_16;
layout (binding = 15) uniform sampler3D fp_t_tcb_14;
layout (binding = 16) uniform sampler2D fp_t_tcb_1E;
layout (location = 2) in vec4 in_attr2;
layout (location = 3) in vec4 in_attr3;
layout (location = 4) in vec4 in_attr4;
layout (location = 5) in vec4 in_attr5;
layout (location = 6) in vec4 in_attr6;
layout (location = 7) in vec4 in_attr7;
layout (location = 8) in vec4 in_attr8;
layout (location = 12) in vec4 in_attr12;
layout (location = 14) in vec4 in_attr14;

layout (location = 0) out vec4 out_attr0;

float Helper_SwizzleAdd(float x, float y, int mask)
{
    vec4 xLut = vec4(1.0, -1.0, 1.0, 0.0);
    vec4 yLut = vec4(1.0, 1.0, -1.0, 1.0);
    int lutIdx = (mask >> (int(gl_SubGroupInvocationARB & 3u) * 2)) & 3;
    return x * xLut[lutIdx] + y * yLut[lutIdx];
}

int Shuffle(int a0, int a1, int a2, out int a3);

int Shuffle(int a0, int a1, int a2, out int a3)
{
    int temp_0;
    int temp_1;
    uint temp_2;
    int temp_3;
    int temp_4;
    int temp_5;
    bool temp_6;
    precise float temp_7;
    uint temp_8;
    temp_0 = a1 & 31;
    temp_1 = a2 & 31;
    temp_2 = uint(a2) >> 8;
    temp_3 = int(temp_2) & 31;
    temp_4 = int(gl_SubGroupInvocationARB) & temp_3;
    temp_5 = temp_0 & ~temp_3 | temp_4;
    temp_6 = uint(temp_5) <= (uint(temp_1 & ~temp_3 | temp_4));
    a3 = (temp_6 ? -1 : 0);
    temp_7 = readInvocationARB(intBitsToFloat(a0), uint(temp_5));
    temp_8 = uint(temp_6 ? floatBitsToInt(temp_7) : a0);
    return int(temp_8);
}

void main()
{
    precise vec2 temp_9;
    precise float temp_10;
    precise float temp_11;
    precise float temp_12;
    precise float temp_13;
    precise float temp_14;
    precise float temp_15;
    precise float temp_16;
    precise float temp_17;
    precise float temp_18;
    precise float temp_19;
    precise float temp_20;
    precise float temp_21;
    precise float temp_22;
    precise float temp_23;
    precise float temp_24;
    precise float temp_25;
    precise vec2 temp_26;
    precise float temp_27;
    precise float temp_28;
    precise vec2 temp_29;
    precise vec2 temp_30;
    precise float temp_31;
    precise float temp_32;
    precise vec2 temp_33;
    precise float temp_34;
    precise float temp_35;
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
    precise float temp_50;
    precise float temp_51;
    precise float temp_52;
    precise float temp_53;
    precise float temp_54;
    precise float temp_55;
    precise float temp_56;
    precise float temp_57;
    precise float temp_58;
    precise float temp_59;
    precise vec4 temp_60;
    precise float temp_61;
    precise vec2 temp_62;
    precise float temp_63;
    precise vec4 temp_64;
    precise float temp_65;
    precise float temp_66;
    precise float temp_67;
    precise float temp_68;
    precise float temp_69;
    precise float temp_70;
    precise float temp_71;
    precise float temp_72;
    precise float temp_73;
    precise float temp_74;
    precise float temp_75;
    bool temp_76;
    precise float temp_77;
    precise float temp_78;
    precise float temp_79;
    precise float temp_80;
    precise float temp_81;
    precise float temp_82;
    precise float temp_83;
    precise float temp_84;
    precise float temp_85;
    precise float temp_86;
    int temp_87;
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
    bool temp_115;
    bool temp_116;
    int temp_117;
    int temp_118;
    bool temp_119;
    int temp_120;
    int temp_121;
    int temp_122;
    int temp_123;
    precise float temp_124;
    int temp_125;
    precise float temp_126;
    precise float temp_127;
    precise float temp_128;
    precise float temp_129;
    precise float temp_130;
    precise float temp_131;
    precise float temp_132;
    precise float temp_133;
    precise float temp_134;
    precise float temp_135;
    precise float temp_136;
    precise float temp_137;
    precise float temp_138;
    precise float temp_139;
    precise float temp_140;
    int temp_141;
    int temp_142;
    precise float temp_143;
    precise float temp_144;
    int temp_145;
    int temp_146;
    precise float temp_147;
    precise float temp_148;
    precise float temp_149;
    int temp_150;
    int temp_151;
    precise float temp_152;
    precise float temp_153;
    int temp_154;
    int temp_155;
    precise float temp_156;
    precise float temp_157;
    int temp_158;
    int temp_159;
    precise float temp_160;
    int temp_161;
    int temp_162;
    precise float temp_163;
    precise float temp_164;
    precise vec3 temp_165;
    precise float temp_166;
    precise float temp_167;
    precise vec3 temp_168;
    precise float temp_169;
    precise float temp_170;
    precise float temp_171;
    precise float temp_172;
    precise float temp_173;
    precise float temp_174;
    precise float temp_175;
    precise float temp_176;
    precise float temp_177;
    precise float temp_178;
    precise float temp_179;
    precise float temp_180;
    precise float temp_181;
    precise float temp_182;
    precise float temp_183;
    precise float temp_184;
    precise float temp_185;
    precise float temp_186;
    precise float temp_187;
    precise float temp_188;
    precise float temp_189;
    precise float temp_190;
    precise float temp_191;
    precise float temp_192;
    precise float temp_193;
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
    precise float temp_204;
    precise float temp_205;
    precise float temp_206;
    precise float temp_207;
    precise float temp_208;
    precise float temp_209;
    precise float temp_210;
    precise float temp_211;
    precise float temp_212;
    precise float temp_213;
    precise float temp_214;
    precise float temp_215;
    precise float temp_216;
    precise float temp_217;
    precise float temp_218;
    precise float temp_219;
    precise float temp_220;
    precise float temp_221;
    precise float temp_222;
    bool temp_223;
    precise float temp_224;
    precise float temp_225;
    precise float temp_226;
    precise float temp_227;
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
    int temp_244;
    int temp_245;
    int temp_246;
    int temp_247;
    int temp_248;
    int temp_249;
    int temp_250;
    precise float temp_251;
    int temp_252;
    precise float temp_253;
    precise float temp_254;
    bool temp_255;
    precise float temp_256;
    precise float temp_257;
    precise float temp_258;
    precise float temp_259;
    precise float temp_260;
    precise float temp_261;
    precise float temp_262;
    precise float temp_263;
    int temp_264;
    precise float temp_265;
    precise float temp_266;
    precise float temp_267;
    precise float temp_268;
    int temp_269;
    int temp_270;
    int temp_271;
    int temp_272;
    precise float temp_273;
    int temp_274;
    int temp_275;
    precise float temp_276;
    precise float temp_277;
    precise float temp_278;
    int temp_279;
    precise float temp_280;
    int temp_281;
    int temp_282;
    bool temp_283;
    bool temp_284;
    bool temp_285;
    precise float temp_286;
    bool temp_287;
    precise float temp_288;
    precise float temp_289;
    precise float temp_290;
    precise float temp_291;
    precise float temp_292;
    int temp_293;
    precise float temp_294;
    precise float temp_295;
    precise float temp_296;
    precise float temp_297;
    precise float temp_298;
    precise float temp_299;
    precise float temp_300;
    precise float temp_301;
    precise float temp_302;
    precise float temp_303;
    precise float temp_304;
    precise float temp_305;
    precise float temp_306;
    precise float temp_307;
    precise float temp_308;
    precise float temp_309;
    precise float temp_310;
    precise float temp_311;
    bool temp_312;
    precise float temp_313;
    precise float temp_314;
    precise float temp_315;
    int temp_316;
    precise float temp_317;
    int temp_318;
    precise float temp_319;
    int temp_320;
    int temp_321;
    bool temp_322;
    bool temp_323;
    bool temp_324;
    bool temp_325;
    precise float temp_326;
    precise float temp_327;
    precise float temp_328;
    precise float temp_329;
    precise float temp_330;
    precise float temp_331;
    precise float temp_332;
    precise float temp_333;
    precise float temp_334;
    precise float temp_335;
    precise float temp_336;
    precise float temp_337;
    precise float temp_338;
    precise float temp_339;
    precise float temp_340;
    precise float temp_341;
    int temp_342;
    precise float temp_343;
    precise float temp_344;
    bool temp_345;
    precise float temp_346;
    bool temp_347;
    precise float temp_348;
    precise float temp_349;
    bool temp_350;
    precise float temp_351;
    precise float temp_352;
    precise float temp_353;
    int temp_354;
    bool temp_355;
    bool temp_356;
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
    int temp_372;
    int temp_373;
    int temp_374;
    bool temp_375;
    precise float temp_376;
    precise float temp_377;
    int temp_378;
    int temp_379;
    int temp_380;
    int temp_381;
    int temp_382;
    int temp_383;
    int temp_384;
    bool temp_385;
    int temp_386;
    precise float temp_387;
    bool temp_388;
    precise float temp_389;
    int temp_390;
    int temp_391;
    int temp_392;
    int temp_393;
    int temp_394;
    int temp_395;
    int temp_396;
    bool temp_397;
    int temp_398;
    precise float temp_399;
    int temp_400;
    int temp_401;
    int temp_402;
    precise float temp_403;
    int temp_404;
    int temp_405;
    int temp_406;
    precise float temp_407;
    precise float temp_408;
    int temp_409;
    precise float temp_410;
    bool temp_411;
    precise float temp_412;
    precise float temp_413;
    precise float temp_414;
    int temp_415;
    int temp_416;
    int temp_417;
    int temp_418;
    precise float temp_419;
    int temp_420;
    precise float temp_421;
    int temp_422;
    precise float temp_423;
    int temp_424;
    int temp_425;
    int temp_426;
    int temp_427;
    int temp_428;
    int temp_429;
    int temp_430;
    int temp_431;
    bool temp_432;
    int temp_433;
    int temp_434;
    int temp_435;
    int temp_436;
    int temp_437;
    precise float temp_438;
    int temp_439;
    int temp_440;
    int temp_441;
    precise float temp_442;
    precise float temp_443;
    int temp_444;
    int temp_445;
    precise float temp_446;
    precise float temp_447;
    precise float temp_448;
    int temp_449;
    int temp_450;
    bool temp_451;
    int temp_452;
    int temp_453;
    int temp_454;
    precise float temp_455;
    int temp_456;
    int temp_457;
    int temp_458;
    int temp_459;
    int temp_460;
    int temp_461;
    precise float temp_462;
    int temp_463;
    precise float temp_464;
    int temp_465;
    precise float temp_466;
    precise float temp_467;
    int temp_468;
    int temp_469;
    int temp_470;
    int temp_471;
    int temp_472;
    int temp_473;
    int temp_474;
    bool temp_475;
    int temp_476;
    int temp_477;
    int temp_478;
    int temp_479;
    int temp_480;
    precise float temp_481;
    int temp_482;
    int temp_483;
    precise float temp_484;
    precise float temp_485;
    int temp_486;
    int temp_487;
    precise float temp_488;
    int temp_489;
    precise float temp_490;
    precise float temp_491;
    precise float temp_492;
    precise float temp_493;
    precise float temp_494;
    precise float temp_495;
    precise float temp_496;
    int temp_497;
    int temp_498;
    int temp_499;
    int temp_500;
    int temp_501;
    int temp_502;
    int temp_503;
    int temp_504;
    precise float temp_505;
    precise float temp_506;
    precise float temp_507;
    precise float temp_508;
    precise float temp_509;
    bool temp_510;
    bool temp_511;
    int temp_512;
    bool temp_513;
    bool temp_514;
    precise float temp_515;
    precise float temp_516;
    int temp_517;
    int temp_518;
    int temp_519;
    int temp_520;
    bool temp_521;
    int temp_522;
    int temp_523;
    int temp_524;
    int temp_525;
    bool temp_526;
    bool temp_527;
    uint temp_528;
    precise float temp_529;
    uint temp_530;
    precise float temp_531;
    bool temp_532;
    bool temp_533;
    precise float temp_534;
    bool temp_535;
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
    int temp_553;
    int temp_554;
    int temp_555;
    int temp_556;
    int temp_557;
    int temp_558;
    bool temp_559;
    bool temp_560;
    precise float temp_561;
    bool temp_562;
    bool temp_563;
    bool temp_564;
    precise float temp_565;
    precise float temp_566;
    uint temp_567;
    precise float temp_568;
    bool temp_569;
    bool temp_570;
    precise float temp_571;
    precise float temp_572;
    precise float temp_573;
    precise float temp_574;
    precise float temp_575;
    precise float temp_576;
    precise float temp_577;
    precise float temp_578;
    precise float temp_579;
    precise float temp_580;
    precise float temp_581;
    precise float temp_582;
    precise float temp_583;
    precise float temp_584;
    precise float temp_585;
    precise float temp_586;
    precise float temp_587;
    precise float temp_588;
    precise float temp_589;
    precise float temp_590;
    precise float temp_591;
    precise float temp_592;
    bool temp_593;
    precise float temp_594;
    precise float temp_595;
    precise float temp_596;
    precise float temp_597;
    precise float temp_598;
    precise float temp_599;
    precise float temp_600;
    precise float temp_601;
    precise float temp_602;
    precise float temp_603;
    precise float temp_604;
    precise float temp_605;
    precise float temp_606;
    precise float temp_607;
    precise float temp_608;
    precise float temp_609;
    precise float temp_610;
    precise float temp_611;
    precise float temp_612;
    precise float temp_613;
    precise float temp_614;
    precise float temp_615;
    precise float temp_616;
    precise float temp_617;
    precise float temp_618;
    precise float temp_619;
    int temp_620;
    int temp_621;
    int temp_622;
    int temp_623;
    int temp_624;
    int temp_625;
    int temp_626;
    int temp_627;
    int temp_628;
    precise float temp_629;
    precise float temp_630;
    precise float temp_631;
    int temp_632;
    int temp_633;
    int temp_634;
    int temp_635;
    int temp_636;
    int temp_637;
    int temp_638;
    int temp_639;
    int temp_640;
    bool temp_641;
    precise float temp_642;
    precise float temp_643;
    precise float temp_644;
    precise float temp_645;
    precise float temp_646;
    precise float temp_647;
    precise float temp_648;
    precise float temp_649;
    precise float temp_650;
    precise float temp_651;
    precise float temp_652;
    precise float temp_653;
    precise float temp_654;
    precise float temp_655;
    bool temp_656;
    bool temp_657;
    precise float temp_658;
    uint temp_659;
    precise float temp_660;
    bool temp_661;
    bool temp_662;
    precise float temp_663;
    precise float temp_664;
    precise float temp_665;
    precise float temp_666;
    precise float temp_667;
    precise float temp_668;
    precise float temp_669;
    precise float temp_670;
    precise float temp_671;
    precise float temp_672;
    precise float temp_673;
    precise float temp_674;
    precise float temp_675;
    precise float temp_676;
    precise float temp_677;
    precise float temp_678;
    precise float temp_679;
    precise float temp_680;
    precise float temp_681;
    precise float temp_682;
    precise float temp_683;
    bool temp_684;
    precise float temp_685;
    precise float temp_686;
    precise float temp_687;
    precise float temp_688;
    precise float temp_689;
    precise float temp_690;
    precise float temp_691;
    precise float temp_692;
    precise float temp_693;
    precise float temp_694;
    precise float temp_695;
    precise float temp_696;
    precise float temp_697;
    precise float temp_698;
    precise float temp_699;
    precise float temp_700;
    precise float temp_701;
    precise float temp_702;
    precise float temp_703;
    precise float temp_704;
    precise float temp_705;
    precise float temp_706;
    precise float temp_707;
    precise float temp_708;
    precise float temp_709;
    precise float temp_710;
    precise float temp_711;
    precise float temp_712;
    bool temp_713;
    int temp_714;
    int temp_715;
    int temp_716;
    int temp_717;
    int temp_718;
    int temp_719;
    int temp_720;
    bool temp_721;
    int temp_722;
    int temp_723;
    int temp_724;
    int temp_725;
    int temp_726;
    precise float temp_727;
    precise float temp_728;
    int temp_729;
    int temp_730;
    int temp_731;
    int temp_732;
    int temp_733;
    int temp_734;
    int temp_735;
    bool temp_736;
    int temp_737;
    int temp_738;
    int temp_739;
    int temp_740;
    int temp_741;
    precise float temp_742;
    int temp_743;
    precise float temp_744;
    bool temp_745;
    int temp_746;
    int temp_747;
    precise float temp_748;
    int temp_749;
    int temp_750;
    int temp_751;
    int temp_752;
    int temp_753;
    int temp_754;
    int temp_755;
    bool temp_756;
    int temp_757;
    int temp_758;
    int temp_759;
    int temp_760;
    int temp_761;
    precise float temp_762;
    int temp_763;
    int temp_764;
    int temp_765;
    precise float temp_766;
    bool temp_767;
    precise float temp_768;
    precise float temp_769;
    int temp_770;
    int temp_771;
    int temp_772;
    precise float temp_773;
    precise float temp_774;
    int temp_775;
    int temp_776;
    int temp_777;
    precise float temp_778;
    precise float temp_779;
    precise float temp_780;
    precise float temp_781;
    int temp_782;
    precise float temp_783;
    precise float temp_784;
    precise float temp_785;
    precise float temp_786;
    int temp_787;
    precise float temp_788;
    bool temp_789;
    precise float temp_790;
    precise float temp_791;
    precise float temp_792;
    precise float temp_793;
    int temp_794;
    int temp_795;
    int temp_796;
    precise float temp_797;
    precise float temp_798;
    precise float temp_799;
    precise float temp_800;
    precise float temp_801;
    precise float temp_802;
    int temp_803;
    int temp_804;
    precise float temp_805;
    precise float temp_806;
    precise float temp_807;
    precise float temp_808;
    precise float temp_809;
    precise float temp_810;
    precise float temp_811;
    int temp_812;
    int temp_813;
    precise float temp_814;
    int temp_815;
    int temp_816;
    precise float temp_817;
    int temp_818;
    precise float temp_819;
    precise float temp_820;
    precise float temp_821;
    precise float temp_822;
    precise float temp_823;
    precise float temp_824;
    int temp_825;
    int temp_826;
    precise float temp_827;
    precise float temp_828;
    precise float temp_829;
    precise float temp_830;
    precise float temp_831;
    precise float temp_832;
    int temp_833;
    int temp_834;
    int temp_835;
    precise float temp_836;
    int temp_837;
    int temp_838;
    precise float temp_839;
    int temp_840;
    int temp_841;
    precise float temp_842;
    int temp_843;
    precise float temp_844;
    precise float temp_845;
    precise float temp_846;
    precise float temp_847;
    precise float temp_848;
    precise float temp_849;
    bool temp_850;
    precise float temp_851;
    int temp_852;
    precise float temp_853;
    precise float temp_854;
    precise float temp_855;
    precise float temp_856;
    int temp_857;
    int temp_858;
    int temp_859;
    precise float temp_860;
    precise float temp_861;
    precise float temp_862;
    precise float temp_863;
    precise float temp_864;
    precise float temp_865;
    precise float temp_866;
    precise float temp_867;
    precise float temp_868;
    precise float temp_869;
    precise float temp_870;
    precise float temp_871;
    precise float temp_872;
    precise float temp_873;
    precise float temp_874;
    precise float temp_875;
    precise float temp_876;
    precise float temp_877;
    precise float temp_878;
    precise float temp_879;
    precise float temp_880;
    int temp_881;
    precise float temp_882;
    precise float temp_883;
    precise float temp_884;
    int temp_885;
    int temp_886;
    precise float temp_887;
    precise float temp_888;
    bool temp_889;
    precise float temp_890;
    precise float temp_891;
    precise float temp_892;
    precise float temp_893;
    int temp_894;
    precise float temp_895;
    int temp_896;
    int temp_897;
    int temp_898;
    int temp_899;
    precise float temp_900;
    precise float temp_901;
    precise float temp_902;
    precise float temp_903;
    precise float temp_904;
    precise float temp_905;
    precise float temp_906;
    precise float temp_907;
    precise float temp_908;
    precise float temp_909;
    precise float temp_910;
    precise float temp_911;
    precise float temp_912;
    precise float temp_913;
    precise float temp_914;
    precise float temp_915;
    precise float temp_916;
    precise float temp_917;
    precise float temp_918;
    precise float temp_919;
    precise float temp_920;
    precise float temp_921;
    precise float temp_922;
    precise float temp_923;
    precise float temp_924;
    precise float temp_925;
    precise float temp_926;
    precise float temp_927;
    precise float temp_928;
    precise float temp_929;
    precise float temp_930;
    precise float temp_931;
    precise float temp_932;
    precise float temp_933;
    precise float temp_934;
    precise float temp_935;
    precise float temp_936;
    precise float temp_937;
    precise float temp_938;
    precise float temp_939;
    precise float temp_940;
    precise float temp_941;
    precise float temp_942;
    precise float temp_943;
    precise float temp_944;
    precise float temp_945;
    precise float temp_946;
    precise float temp_947;
    precise float temp_948;
    precise float temp_949;
    precise float temp_950;
    bool temp_951;
    precise float temp_952;
    precise float temp_953;
    precise float temp_954;
    precise float temp_955;
    precise float temp_956;
    precise float temp_957;
    precise float temp_958;
    precise float temp_959;
    int temp_960;
    precise float temp_961;
    precise float temp_962;
    precise float temp_963;
    precise float temp_964;
    bool temp_965;
    precise float temp_966;
    precise float temp_967;
    precise float temp_968;
    precise float temp_969;
    precise float temp_970;
    precise float temp_971;
    precise float temp_972;
    precise float temp_973;
    precise float temp_974;
    precise float temp_975;
    precise float temp_976;
    precise float temp_977;
    precise float temp_978;
    precise float temp_979;
    precise float temp_980;
    precise float temp_981;
    precise float temp_982;
    precise float temp_983;
    int temp_984;
    precise float temp_985;
    bool temp_986;
    precise float temp_987;
    precise float temp_988;
    precise float temp_989;
    precise float temp_990;
    precise float temp_991;
    precise float temp_992;
    precise float temp_993;
    precise float temp_994;
    precise float temp_995;
    precise float temp_996;
    precise float temp_997;
    precise float temp_998;
    precise float temp_999;
    precise float temp_1000;
    precise float temp_1001;
    precise float temp_1002;
    precise float temp_1003;
    precise float temp_1004;
    precise float temp_1005;
    precise float temp_1006;
    precise float temp_1007;
    precise float temp_1008;
    precise float temp_1009;
    precise float temp_1010;
    precise float temp_1011;
    precise float temp_1012;
    precise float temp_1013;
    precise float temp_1014;
    precise float temp_1015;
    precise float temp_1016;
    precise float temp_1017;
    precise float temp_1018;
    precise float temp_1019;
    precise float temp_1020;
    precise float temp_1021;
    precise float temp_1022;
    precise float temp_1023;
    precise float temp_1024;
    precise float temp_1025;
    precise float temp_1026;
    precise float temp_1027;
    precise float temp_1028;
    precise float temp_1029;
    precise float temp_1030;
    precise float temp_1031;
    precise float temp_1032;
    precise float temp_1033;
    precise float temp_1034;
    precise float temp_1035;
    precise float temp_1036;
    precise float temp_1037;
    uint temp_1038;
    precise float temp_1039;
    bool temp_1040;
    bool temp_1041;
    precise float temp_1042;
    precise float temp_1043;
    precise float temp_1044;
    precise float temp_1045;
    precise float temp_1046;
    precise float temp_1047;
    precise float temp_1048;
    precise float temp_1049;
    precise float temp_1050;
    precise float temp_1051;
    precise float temp_1052;
    precise float temp_1053;
    precise float temp_1054;
    precise float temp_1055;
    precise float temp_1056;
    precise float temp_1057;
    precise float temp_1058;
    precise float temp_1059;
    precise float temp_1060;
    precise float temp_1061;
    precise float temp_1062;
    precise float temp_1063;
    precise float temp_1064;
    precise float temp_1065;
    precise float temp_1066;
    precise float temp_1067;
    precise float temp_1068;
    precise float temp_1069;
    precise float temp_1070;
    precise float temp_1071;
    precise float temp_1072;
    precise float temp_1073;
    precise float temp_1074;
    precise float temp_1075;
    precise float temp_1076;
    precise float temp_1077;
    precise float temp_1078;
    precise float temp_1079;
    precise float temp_1080;
    precise float temp_1081;
    precise float temp_1082;
    precise float temp_1083;
    precise float temp_1084;
    precise float temp_1085;
    precise float temp_1086;
    precise float temp_1087;
    precise float temp_1088;
    precise float temp_1089;
    precise float temp_1090;
    precise float temp_1091;
    precise float temp_1092;
    precise float temp_1093;
    precise float temp_1094;
    precise float temp_1095;
    precise float temp_1096;
    precise float temp_1097;
    precise float temp_1098;
    precise float temp_1099;
    precise float temp_1100;
    int temp_1101;
    int temp_1102;
    int temp_1103;
    precise float temp_1104;
    int temp_1105;
    int temp_1106;
    precise float temp_1107;
    int temp_1108;
    int temp_1109;
    precise float temp_1110;
    int temp_1111;
    precise float temp_1112;
    int temp_1113;
    precise float temp_1114;
    precise float temp_1115;
    precise float temp_1116;
    precise float temp_1117;
    precise float temp_1118;
    int temp_1119;
    int temp_1120;
    precise float temp_1121;
    precise float temp_1122;
    precise float temp_1123;
    precise float temp_1124;
    precise float temp_1125;
    precise float temp_1126;
    int temp_1127;
    int temp_1128;
    precise float temp_1129;
    precise float temp_1130;
    precise float temp_1131;
    int temp_1132;
    bool temp_1133;
    precise float temp_1134;
    precise float temp_1135;
    precise float temp_1136;
    precise float temp_1137;
    precise float temp_1138;
    precise float temp_1139;
    precise float temp_1140;
    precise float temp_1141;
    precise float temp_1142;
    precise float temp_1143;
    precise float temp_1144;
    precise vec4 temp_1145;
    precise float temp_1146;
    precise float temp_1147;
    precise float temp_1148;
    precise float temp_1149;
    precise float temp_1150;
    precise float temp_1151;
    precise float temp_1152;
    precise float temp_1153;
    precise float temp_1154;
    precise vec3 temp_1155;
    precise float temp_1156;
    precise float temp_1157;
    precise float temp_1158;
    precise float temp_1159;
    precise float temp_1160;
    precise float temp_1161;
    precise float temp_1162;
    precise float temp_1163;
    precise float temp_1164;
    precise float temp_1165;
    precise float temp_1166;
    precise float temp_1167;
    precise float temp_1168;
    precise float temp_1169;
    precise vec3 temp_1170;
    precise float temp_1171;
    precise float temp_1172;
    precise float temp_1173;
    precise float temp_1174;
    precise float temp_1175;
    precise float temp_1176;
    precise float temp_1177;
    precise float temp_1178;
    precise float temp_1179;
    precise float temp_1180;
    precise float temp_1181;
    precise float temp_1182;
    precise float temp_1183;
    precise float temp_1184;
    precise float temp_1185;
    precise float temp_1186;
    precise float temp_1187;
    bool temp_1188;
    precise float temp_1189;
    precise float temp_1190;
    precise float temp_1191;
    precise float temp_1192;
    precise float temp_1193;
    precise float temp_1194;
    precise float temp_1195;
    precise float temp_1196;
    bool temp_1197;
    precise float temp_1198;
    precise float temp_1199;
    precise float temp_1200;
    precise float temp_1201;
    precise float temp_1202;
    precise float temp_1203;
    precise float temp_1204;
    int temp_1205;
    int temp_1206;
    precise float temp_1207;
    precise float temp_1208;
    precise float temp_1209;
    precise float temp_1210;
    precise float temp_1211;
    precise float temp_1212;
    precise float temp_1213;
    precise float temp_1214;
    precise float temp_1215;
    precise float temp_1216;
    precise float temp_1217;
    precise float temp_1218;
    precise float temp_1219;
    precise float temp_1220;
    precise float temp_1221;
    precise vec3 temp_1222;
    precise vec3 temp_1223;
    precise vec4 temp_1224;
    precise float temp_1225;
    precise float temp_1226;
    precise float temp_1227;
    bool temp_1228;
    precise float temp_1229;
    precise float temp_1230;
    precise float temp_1231;
    precise float temp_1232;
    precise float temp_1233;
    precise float temp_1234;
    precise float temp_1235;
    precise float temp_1236;
    precise float temp_1237;
    precise float temp_1238;
    precise float temp_1239;
    precise float temp_1240;
    temp_1133 = false;
    temp_1041 = false;
    temp_1040 = false;
    temp_767 = false;
    temp_656 = false;
    temp_641 = false;
    temp_662 = false;
    temp_661 = false;
    temp_570 = false;
    temp_569 = false;
    temp_9 = texture(fp_t_tcb_A, vec2(in_attr8.x, in_attr8.y)).xy;
    temp_10 = in_attr6.x;
    temp_11 = in_attr6.y;
    temp_12 = in_attr7.x;
    temp_13 = in_attr7.y;
    temp_14 = fp_c3.data[20].x * fp_c5.data[19].z;
    temp_15 = fp_c3.data[20].x * fp_c5.data[19].w;
    temp_16 = temp_14 + 0.5;
    temp_17 = temp_15 + 0.5;
    temp_18 = temp_14 + (-(floor(temp_14)));
    temp_19 = temp_18 * fp_c5.data[19].x;
    temp_20 = (temp_16 + (-(floor(temp_16)))) * fp_c5.data[19].x;
    temp_21 = temp_15 + (-(floor(temp_15)));
    temp_22 = temp_21 * fp_c5.data[19].y;
    temp_23 = (temp_17 + (-(floor(temp_17)))) * fp_c5.data[19].y;
    temp_24 = fma(temp_9.x, 2.0, -1.0);
    temp_25 = fma(temp_9.y, 2.0, -1.0);
    temp_26 = texture(fp_t_tcb_8, vec2(fma((-(temp_24)), temp_19, temp_10), fma((-(temp_25)), temp_19, temp_11))).xy;
    temp_27 = temp_26.x;
    temp_28 = temp_26.y;
    temp_29 = texture(fp_t_tcb_8, vec2(fma((-(temp_24)), temp_20, temp_10), fma((-(temp_25)), temp_20, temp_11))).xy;
    temp_30 = texture(fp_t_tcb_8, vec2(fma((-(temp_24)), temp_22, temp_12), fma((-(temp_25)), temp_22, temp_13))).xy;
    temp_31 = temp_30.x;
    temp_32 = temp_30.y;
    temp_33 = texture(fp_t_tcb_8, vec2(fma((-(temp_24)), temp_23, temp_12), fma((-(temp_25)), temp_23, temp_13))).xy;
    temp_34 = in_attr3.y;
    temp_35 = in_attr3.x;
    temp_36 = in_attr3.z;
    temp_37 = clamp(abs(temp_18 + -0.5) * 2.0, 0.0, 1.0);
    temp_38 = gl_FragCoord.x * fp_c3.data[18].z;
    temp_39 = fma(fp_c4.data[4].z, fp_c3.data[0].z, fma(fp_c4.data[4].x, fp_c3.data[0].x, fp_c4.data[4].y * fp_c3.data[0].y)) + fp_c3.data[0].w + fma(temp_36, fp_c3.data[0].z, fma(temp_35, fp_c3.data[0].x, temp_34 * fp_c3.data[0].y));
    temp_40 = fma(fp_c4.data[4].z, fp_c3.data[1].z, fma(fp_c4.data[4].x, fp_c3.data[1].x, fp_c4.data[4].y * fp_c3.data[1].y)) + fp_c3.data[1].w + fma(temp_36, fp_c3.data[1].z, fma(temp_35, fp_c3.data[1].x, temp_34 * fp_c3.data[1].y));
    temp_41 = gl_FragCoord.y * fp_c3.data[18].w;
    temp_42 = fma(fp_c4.data[4].z, fp_c3.data[2].z, fma(fp_c4.data[4].x, fp_c3.data[2].x, fp_c4.data[4].y * fp_c3.data[2].y)) + fp_c3.data[2].w + fma(temp_36, fp_c3.data[2].z, fma(temp_35, fp_c3.data[2].x, temp_34 * fp_c3.data[2].y));
    temp_43 = fma(temp_42, temp_42, fma(temp_39, temp_39, temp_40 * temp_40));
    temp_44 = temp_40 * inversesqrt(temp_43);
    temp_45 = temp_39 * inversesqrt(temp_43);
    temp_46 = temp_42 * inversesqrt(temp_43);
    temp_47 = clamp(abs(temp_21 + -0.5) * 2.0, 0.0, 1.0);
    temp_48 = clamp(fma(clamp(fma(in_attr2.z, temp_46, fma(in_attr2.x, temp_45, in_attr2.y * temp_44)) + 1.0, 0.0, 1.0), 2.50000024, -1.50000024), 0.0, 1.0);
    temp_49 = fma((-(temp_48)), temp_48, 1.0);
    temp_50 = clamp(fma(sqrt(temp_43), 0.00999999978, -0.5), 0.0, 1.0);
    temp_51 = fma(clamp(sqrt(temp_43) * 0.25, 0.0, 1.0), -0.850000024, 0.850000024);
    temp_52 = fma(min(temp_49, fma((-(temp_50)), temp_50, 1.0)), 0.899999976, 0.100000001);
    temp_53 = fma((-(temp_51)), temp_51, 1.0) * fp_c5.data[18].x * (-(1.0 / (temp_42 * fp_c3.data[17].y)));
    temp_54 = temp_52 * min(max(fma(temp_49, fma(fma(temp_37, (-(temp_27)) + temp_29.x, temp_27), 2.0, -1.0), fma(fma(temp_47, (-(temp_31)) + temp_33.x, temp_31), 2.0, -1.0)), -1.0), 1.0);
    temp_55 = temp_36 + fp_c4.data[4].z;
    temp_56 = temp_52 * min(max(fma(temp_49, fma(fma(temp_37, (-(temp_28)) + temp_29.y, temp_28), 2.0, -1.0), fma(fma(temp_47, (-(temp_32)) + temp_33.y, temp_32), 2.0, -1.0)), -1.0), 1.0);
    temp_57 = temp_35 + fp_c4.data[4].x;
    temp_58 = temp_54 * temp_53;
    temp_59 = temp_56 * temp_53;
    temp_60 = texture(fp_t_tcb_10, vec2(temp_38, temp_41)).xyzw;
    temp_61 = temp_60.x;
    temp_62 = texture(fp_t_tcb_12, vec2(fma(temp_57, fp_c6.data[41].z, (-(fp_c6.data[41].x))), fma(temp_55, fp_c6.data[41].w, (-(fp_c6.data[41].y))))).yz;
    temp_63 = temp_62.y;
    temp_64 = textureGather(fp_t_tcb_30, vec2(temp_38 + temp_58, temp_41 + temp_59), 0).xyzw;
    temp_65 = temp_34 + fp_c4.data[4].y;
    temp_66 = in_attr5.x;
    temp_67 = in_attr5.z;
    temp_68 = clamp(((-(temp_65 + -0.200000003)) + fp_c3.data[12].w) * 2.5, 0.0, 1.0);
    temp_69 = fma(fma(temp_68, -2.0, 3.0) * (temp_68 * temp_68), 0.399999976, 0.600000024);
    temp_70 = temp_63 * temp_69;
    temp_71 = temp_62.x * temp_69;
    temp_72 = (-(temp_65)) + (temp_60.z + fp_c3.data[12].w);
    temp_73 = in_attr5.y;
    temp_74 = min((-(temp_42)), temp_60.y) > max(temp_61, fp_c3.data[14].x) ? temp_72 : 0.0;
    temp_75 = fma(temp_71, temp_71, temp_70 * temp_70);
    temp_76 = temp_74 > 0.0;
    temp_77 = sqrt(clamp((-(temp_75)) + 1.0, 0.0, 1.0));
    temp_78 = temp_63;
    temp_79 = temp_75;
    temp_80 = temp_72;
    if (!temp_76)
    {
        temp_78 = fp_c6.data[5].y;
        temp_79 = fp_c6.data[5].x;
        temp_80 = fp_c6.data[5].z;
    }
    temp_81 = temp_78;
    temp_82 = temp_79;
    temp_83 = temp_80;
    temp_84 = temp_82;
    temp_85 = temp_81;
    temp_86 = temp_83;
    if (!(!temp_76))
    {
        temp_87 = int(trunc(min(max(0.0, temp_60.w), 4.5999999))) << 5;
        temp_88 = temp_74 * (1.0 / (-(fp_c6.data[23].y))) * fp_c6.data[(int(uint(temp_87) >> 4)) + 46].x;
        temp_84 = exp2(temp_88 * (-(fp_c6.data[(int(uint(temp_87) >> 4)) + 45].x))) * fp_c6.data[5].x;
        temp_85 = exp2(temp_88 * (-(fp_c6.data[(int(uint(temp_87) >> 4)) + 45].y))) * fp_c6.data[5].y;
        temp_86 = exp2(temp_88 * (-(fp_c6.data[(int(uint(temp_87) >> 4)) + 45].z))) * fp_c6.data[5].z;
    }
    temp_89 = temp_84;
    temp_90 = temp_85;
    temp_91 = temp_86;
    temp_92 = fma(temp_54, 1.00393701, -0.003937006);
    temp_93 = fma(temp_56, 1.00393701, -0.003937006);
    temp_94 = fma(temp_70, fp_c3.data[0].z, fma(temp_71, fp_c3.data[0].x, temp_77 * fp_c3.data[0].y));
    temp_95 = fma(temp_70, fp_c3.data[2].z, fma(temp_71, fp_c3.data[2].x, temp_77 * fp_c3.data[2].y));
    temp_96 = fma(temp_70, fp_c3.data[1].z, fma(temp_71, fp_c3.data[1].x, temp_77 * fp_c3.data[1].y));
    temp_97 = in_attr4.x * temp_93;
    temp_98 = sqrt(clamp((-(fma(temp_92, temp_92, temp_93 * temp_93))) + 1.0, 0.0, 1.0));
    temp_99 = fma(temp_67, temp_96, (-(temp_73 * temp_95)));
    temp_100 = fma(temp_96, temp_98, fma(temp_73, temp_92, temp_97 * fma(temp_66, temp_95, (-(temp_67 * temp_94)))));
    temp_101 = fma(temp_94, temp_98, fma(temp_66, temp_92, temp_97 * temp_99));
    temp_102 = fma(temp_95, temp_98, fma(temp_67, temp_92, temp_97 * fma(temp_73, temp_94, (-(temp_66 * temp_96)))));
    temp_103 = inversesqrt(fma(temp_102, temp_102, fma(temp_101, temp_101, temp_100 * temp_100)));
    temp_104 = temp_100 * temp_103;
    temp_105 = temp_101 * temp_103;
    temp_106 = temp_102 * temp_103;
    temp_107 = fma(temp_46, temp_106, fma(temp_45, temp_105, temp_44 * temp_104));
    temp_108 = temp_107 + temp_107;
    temp_109 = fma(temp_104, (-(temp_108)), temp_44);
    temp_110 = fma(temp_105, (-(temp_108)), temp_45);
    temp_111 = fma(temp_106, (-(temp_108)), temp_46);
    temp_112 = fma(temp_110, fp_c3.data[11].x, temp_109 * fp_c3.data[11].y);
    temp_113 = fma(temp_111, fp_c3.data[11].z, temp_112);
    temp_114 = fma(temp_111, fp_c3.data[13].z, fma(temp_110, fp_c3.data[13].x, temp_109 * fp_c3.data[13].y));
    temp_115 = temp_113 != 0.0;
    temp_116 = temp_114 > 0.0 || temp_115;
    temp_117 = floatBitsToInt(temp_99);
    temp_118 = floatBitsToInt(temp_112);
    temp_119 = temp_116;
    if (!temp_115)
    {
        temp_120 = !(temp_114 < 0.0) ? 0 : 1;
        temp_117 = temp_120;
        temp_118 = ~temp_120 + 1 + 1;
    }
    temp_121 = temp_117;
    temp_122 = temp_118;
    temp_123 = temp_122;
    temp_124 = intBitsToFloat(temp_121);
    if (!temp_116)
    {
        temp_123 = ~temp_121 + 1;
    }
    temp_125 = temp_123;
    if (!temp_115)
    {
        temp_124 = float(temp_125) * 1.57079637;
    }
    temp_126 = temp_124;
    temp_127 = temp_126;
    if (!(!temp_115))
    {
        temp_128 = min(abs(temp_113), abs(temp_114)) * (1.0 / max(abs(temp_113), abs(temp_114)));
        temp_129 = temp_128 * temp_128;
        temp_130 = fma(temp_128, temp_129 * fma(temp_129, fma(temp_129, -0.0464964733, 0.159314215), -0.327622771), temp_128);
        temp_131 = temp_130;
        if (abs(temp_114) > abs(temp_113))
        {
            temp_131 = (-(temp_130)) + 1.57079637;
        }
        temp_132 = temp_131;
        temp_133 = temp_132;
        if (!(!(temp_113 < 0.0)))
        {
            temp_133 = (-(temp_132)) + 3.14159274;
        }
        temp_134 = temp_133;
        temp_127 = !(!(temp_114 < 0.0)) ? (-(temp_134)) : temp_134;
    }
    temp_135 = temp_127;
    temp_136 = fma(temp_135, 0.159154937, 1.0);
    temp_137 = fma(temp_95, temp_106, fma(temp_94, temp_105, temp_96 * temp_104));
    temp_138 = fma((-(temp_106)), temp_137, temp_95) * 0.300000012;
    temp_139 = temp_136 + (-(floor(temp_136)));
    temp_140 = clamp((temp_42 + fma(min(min(temp_64.x, temp_64.y), min(temp_64.z, temp_64.w)), fp_c3.data[16].x, fp_c3.data[14].x)) * fp_c5.data[18].y, 0.0, 1.0);
    temp_142 = Shuffle(floatBitsToInt(temp_139), 0, 0x1C03, temp_141);
    temp_143 = fma(temp_135, 0.159154937, 0.5);
    temp_144 = fma((-(temp_105)), temp_137, temp_94) * 0.300000012;
    temp_146 = Shuffle(floatBitsToInt(temp_143), 0, 0x1C03, temp_145);
    temp_147 = fma(fma(temp_59, temp_140, temp_41), 0.5, 0.5);
    temp_148 = Helper_SwizzleAdd(intBitsToFloat(temp_142), temp_139, 235);
    temp_149 = fma((-(temp_104)), temp_137, temp_96) * 0.300000012;
    temp_151 = Shuffle(floatBitsToInt(temp_148), 1, 0x1C03, temp_150);
    temp_152 = fma(fma(temp_58, temp_140, temp_38), 0.5, 0.5);
    temp_153 = Helper_SwizzleAdd(intBitsToFloat(temp_146), temp_143, 235);
    temp_155 = Shuffle(floatBitsToInt(temp_148), 2, 0x1C03, temp_154);
    temp_156 = temp_65 + fma(temp_138, fp_c3.data[12].z, fma(temp_144, fp_c3.data[12].x, temp_149 * fp_c3.data[12].y));
    temp_157 = temp_57 + fma(temp_138, fp_c3.data[11].z, fma(temp_144, fp_c3.data[11].x, temp_149 * fp_c3.data[11].y));
    temp_159 = Shuffle(floatBitsToInt(temp_153), 1, 0x1C03, temp_158);
    temp_160 = temp_55 + fma(temp_138, fp_c3.data[13].z, fma(temp_144, fp_c3.data[13].x, temp_149 * fp_c3.data[13].y));
    temp_162 = Shuffle(floatBitsToInt(temp_153), 2, 0x1C03, temp_161);
    temp_163 = fma(temp_111, fp_c3.data[12].z, fma(temp_110, fp_c3.data[12].x, temp_109 * fp_c3.data[12].y));
    temp_164 = 1.0 / (fma(temp_160, fp_c3.data[0x31A].z, fma(temp_157, fp_c3.data[0x31A].x, temp_156 * fp_c3.data[0x31A].y)) + fp_c3.data[0x31A].w);
    temp_165 = textureGather(fp_t_tcb_30, vec2(fma(0.25, fp_c3.data[18].z, temp_38), fma(0.25, fp_c3.data[18].w, temp_41)), 0).xzw;
    temp_166 = texture(fp_t_tcb_C, vec2(!(!(abs(intBitsToFloat(temp_159)) + abs(intBitsToFloat(temp_162)) + -9.99999975E-05 < abs(intBitsToFloat(temp_151)) + abs(intBitsToFloat(temp_155)))) ? temp_143 : 0.0, fma(temp_163, 0.5, 0.5))).x;
    temp_167 = texture(fp_t_tcb_2C, vec2((fma(temp_160, fp_c3.data[0x317].z, fma(temp_157, fp_c3.data[0x317].x, temp_156 * fp_c3.data[0x317].y)) + fp_c3.data[0x317].w) * temp_164, (fma(temp_160, fp_c3.data[0x318].z, fma(temp_157, fp_c3.data[0x318].x, temp_156 * fp_c3.data[0x318].y)) + fp_c3.data[0x318].w) * temp_164)).x;
    temp_168 = texture(fp_t_tcb_2E, vec2(abs(temp_152 + (-(floor(temp_152))) + -0.5) * 2.0, abs(temp_147 + (-(floor(temp_147))) + -0.5) * 2.0)).xyz;
    temp_169 = temp_168.y;
    temp_170 = fma(fp_c3.data[7].z, 0.5, temp_38 + -0.5);
    temp_171 = fp_c3.data[17].x * -2.0;
    temp_172 = clamp(temp_107 + 1.0, 0.0, 1.0);
    temp_173 = fma(fp_c3.data[8].z, -0.5, temp_41 + -0.5);
    temp_174 = fp_c3.data[17].y * 2.0;
    temp_175 = temp_171 * temp_170;
    temp_176 = temp_174 * temp_173;
    temp_177 = clamp(fma(temp_172, 2.50000024, -1.50000024), 0.0, 1.0);
    temp_178 = temp_40 + temp_149;
    temp_179 = in_attr12.x;
    temp_180 = temp_39 + temp_144;
    temp_181 = temp_42 + temp_138;
    temp_182 = temp_179 * fma(clamp(fma(temp_163, 50.0, 0.5), 0.0, 1.0), 0.949999988, 0.0500000007);
    temp_183 = fma(temp_165.z, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_184 = fma(temp_165.y, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_185 = fma(temp_165.x, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_186 = temp_175 * (-(temp_183));
    temp_187 = temp_176 * (-(temp_183));
    temp_188 = temp_183 + (-(temp_184));
    temp_189 = temp_183 + (-(temp_185));
    temp_190 = fma(temp_175, (-(temp_185)), (-(temp_186)));
    temp_191 = fma(temp_171 * (temp_170 + fp_c3.data[18].z), (-(temp_184)), (-(temp_186)));
    temp_192 = fma(temp_176, (-(temp_184)), (-(temp_187)));
    temp_193 = fma(temp_174 * (temp_173 + fp_c3.data[18].w), (-(temp_185)), (-(temp_187)));
    temp_194 = fma(temp_191, temp_189, (-(temp_188 * temp_190)));
    temp_195 = fma(temp_188, temp_193, (-(temp_192 * temp_189)));
    temp_196 = fma(temp_192, temp_190, (-(temp_191 * temp_193)));
    temp_197 = inversesqrt(fma(temp_196, temp_196, fma(temp_195, temp_195, temp_194 * temp_194)));
    temp_198 = temp_194 * temp_197;
    temp_199 = temp_195 * temp_197;
    temp_200 = temp_196 * temp_197;
    temp_201 = fma(temp_106, fp_c3.data[11].z, fma(temp_105, fp_c3.data[11].x, temp_104 * fp_c3.data[11].y));
    temp_202 = fma(temp_106, fp_c3.data[12].z, fma(temp_105, fp_c3.data[12].x, temp_104 * fp_c3.data[12].y));
    temp_203 = fma(temp_200, fp_c3.data[11].z, fma(temp_199, fp_c3.data[11].x, temp_198 * fp_c3.data[11].y)) + (-(temp_201));
    temp_204 = fma(temp_106, fp_c3.data[13].z, fma(temp_105, fp_c3.data[13].x, temp_104 * fp_c3.data[13].y));
    temp_205 = fma(temp_200, fp_c3.data[12].z, fma(temp_199, fp_c3.data[12].x, temp_198 * fp_c3.data[12].y)) + (-(temp_202));
    temp_206 = fma(temp_200, fp_c3.data[13].z, fma(temp_199, fp_c3.data[13].x, temp_198 * fp_c3.data[13].y)) + (-(temp_204));
    temp_207 = temp_172 * temp_172;
    temp_208 = fma(temp_205, fp_c6.data[67].w, temp_202);
    temp_209 = fma(temp_206, fp_c6.data[67].w, temp_204);
    temp_210 = fma(temp_203, fp_c6.data[67].w, temp_201);
    temp_211 = temp_168.x * fp_c5.data[8].x;
    temp_212 = fma((-(temp_42)), fp_c6.data[66].z, 1.0) * fma(exp2(log2(abs(clamp(fma((-(fma(temp_206, fp_c6.data[112].w, temp_204))), fp_c6.data[23].z, fma((-(fma(temp_205, fp_c6.data[112].w, temp_202))), fp_c6.data[23].y, (-(fma(temp_203, fp_c6.data[112].w, temp_201) * fp_c6.data[23].x)))), 0.0, 1.0))) * fp_c6.data[112].z), (-(fp_c6.data[112].x)) + fp_c6.data[112].y, fp_c6.data[112].x);
    temp_213 = temp_182 * fp_c5.data[18].w;
    temp_214 = fma(fma(temp_198 + (-(temp_104)), fp_c6.data[112].w, temp_104), temp_212, temp_40);
    temp_215 = fma(fma(temp_199 + (-(temp_105)), fp_c6.data[112].w, temp_105), temp_212, temp_39);
    temp_216 = fma(temp_182 * fma(temp_207 * (temp_172 * temp_207), 0.980000019, 0.0199999996), fp_c5.data[18].z + -1.0, 1.0);
    temp_217 = fma(exp2(log2(abs(clamp(fma((-(temp_209)), fp_c6.data[23].z, fma((-(temp_208)), fp_c6.data[23].y, (-(temp_210 * fp_c6.data[23].x)))), 0.0, 1.0))) * fp_c6.data[67].z), (-(fp_c6.data[67].x)) + fp_c6.data[67].y, fp_c6.data[67].x);
    temp_218 = fma(temp_210, temp_217, temp_57);
    temp_219 = max(0.0, clamp(fma(temp_160, fp_c3.data[0x319].z, fma(temp_157, fp_c3.data[0x319].x, temp_156 * fp_c3.data[0x319].y)) + fp_c3.data[0x319].w, 0.0, 1.0) > temp_167 ? 1.0 : 0.0);
    temp_220 = fma(temp_208, temp_217, temp_65);
    temp_221 = fma(temp_209, temp_217, temp_55);
    temp_222 = fma(fma(temp_200 + (-(temp_106)), fp_c6.data[112].w, temp_106), temp_212, temp_42);
    temp_223 = temp_219 < 1.0 && 0.0 != fp_c6.data[64].z;
    temp_224 = fma(temp_215, fp_c3.data[0x30E].x, temp_214 * fp_c3.data[0x30E].y);
    temp_225 = fma(temp_222, fp_c3.data[0x306].z, fma(temp_215, fp_c3.data[0x306].x, temp_214 * fp_c3.data[0x306].y));
    temp_226 = fma(temp_222, fp_c3.data[0x305].z, fma(temp_215, fp_c3.data[0x305].x, temp_214 * fp_c3.data[0x305].y));
    temp_227 = fma(temp_222, fp_c3.data[0x307].z, fma(temp_215, fp_c3.data[0x307].x, temp_214 * fp_c3.data[0x307].y));
    temp_228 = fma(temp_222, fp_c3.data[0x308].z, fma(temp_215, fp_c3.data[0x308].x, temp_214 * fp_c3.data[0x308].y));
    temp_229 = fma(temp_222, fp_c3.data[0x30A].z, fma(temp_215, fp_c3.data[0x30A].x, temp_214 * fp_c3.data[0x30A].y));
    temp_230 = fma(temp_222, fp_c3.data[0x30B].z, fma(temp_215, fp_c3.data[0x30B].x, temp_214 * fp_c3.data[0x30B].y));
    temp_231 = fma(temp_222, fp_c3.data[0x30D].z, fma(temp_215, fp_c3.data[0x30D].x, temp_214 * fp_c3.data[0x30D].y));
    temp_232 = fma(temp_222, fp_c3.data[0x30E].z, temp_224);
    temp_233 = fma(temp_222, fp_c3.data[0x30F].z, fma(temp_215, fp_c3.data[0x30F].x, temp_214 * fp_c3.data[0x30F].y));
    temp_234 = temp_179 * (temp_166 * temp_166) * fma((-(temp_177)), temp_177, 1.0) * fp_c5.data[12].x;
    temp_235 = fma(temp_46, fp_c3.data[11].z, fma(temp_45, fp_c3.data[11].x, temp_44 * fp_c3.data[11].y));
    temp_236 = fma(temp_46, fp_c3.data[12].z, fma(temp_45, fp_c3.data[12].x, temp_44 * fp_c3.data[12].y));
    temp_237 = fma(temp_46, fp_c3.data[13].z, fma(temp_45, fp_c3.data[13].x, temp_44 * fp_c3.data[13].y));
    temp_238 = fma(temp_49, -0.0500000007, 0.100000001);
    temp_239 = temp_211;
    temp_240 = temp_234;
    temp_241 = temp_232;
    temp_242 = temp_231;
    temp_243 = floatBitsToInt(temp_229);
    temp_244 = floatBitsToInt(temp_228);
    temp_245 = floatBitsToInt(temp_225);
    temp_246 = floatBitsToInt(temp_226);
    temp_247 = floatBitsToInt(temp_233);
    temp_248 = floatBitsToInt(temp_230);
    temp_249 = floatBitsToInt(temp_227);
    temp_250 = 0x3D4CCCCD;
    temp_251 = temp_169;
    temp_252 = floatBitsToInt(temp_224);
    if (!temp_223)
    {
        temp_239 = 0.0;
    }
    temp_253 = temp_239;
    temp_254 = temp_253;
    if (!(!temp_223))
    {
        temp_255 = (-(temp_42)) > fp_c3.data[0x315].y;
        temp_256 = temp_227 + fp_c3.data[0x307].w;
        temp_257 = temp_230 + fp_c3.data[0x30B].w;
        temp_258 = temp_233 + fp_c3.data[0x30F].w;
        temp_259 = fma(temp_222, fp_c3.data[0x304].z, fma(temp_215, fp_c3.data[0x304].x, temp_214 * fp_c3.data[0x304].y)) + fp_c3.data[0x304].w;
        temp_260 = temp_226 + fp_c3.data[0x305].w;
        temp_261 = temp_225 + fp_c3.data[0x306].w;
        temp_262 = temp_228 + fp_c3.data[0x308].w;
        temp_263 = fma(temp_222, fp_c3.data[0x309].z, fma(temp_215, fp_c3.data[0x309].x, temp_214 * fp_c3.data[0x309].y)) + fp_c3.data[0x309].w;
        temp_264 = 2;
        temp_265 = temp_256;
        temp_266 = temp_259;
        temp_267 = temp_260;
        temp_268 = temp_261;
        temp_269 = floatBitsToInt(temp_261);
        temp_270 = floatBitsToInt(temp_260);
        temp_271 = floatBitsToInt(temp_256);
        temp_244 = floatBitsToInt(temp_262);
        temp_247 = floatBitsToInt(temp_258);
        temp_248 = floatBitsToInt(temp_257);
        if (!temp_255)
        {
            temp_264 = 1;
        }
        temp_272 = temp_264;
        temp_273 = temp_229 + fp_c3.data[0x30A].w;
        temp_274 = temp_272;
        temp_243 = floatBitsToInt(temp_273);
        if (!((-(temp_42)) > fp_c3.data[0x315].x))
        {
            temp_274 = !temp_255 ? 0 : 1;
        }
        temp_275 = temp_274;
        temp_276 = fma(temp_222, fp_c3.data[0x30C].z, fma(temp_215, fp_c3.data[0x30C].x, temp_214 * fp_c3.data[0x30C].y)) + fp_c3.data[0x30C].w;
        temp_277 = temp_231 + fp_c3.data[0x30D].w;
        temp_278 = temp_232 + fp_c3.data[0x30E].w;
        temp_279 = temp_275 + 1;
        temp_280 = intBitsToFloat(temp_275);
        if (!((-(temp_42)) > fp_c3.data[0x315].z))
        {
            temp_279 = temp_275;
        }
        temp_281 = temp_279;
        temp_282 = min(temp_281, 2) << 4;
        temp_283 = temp_282 == 0;
        temp_284 = temp_282 == 16;
        temp_285 = temp_282 == 32;
        temp_286 = intBitsToFloat(temp_281);
        temp_287 = temp_285;
        if (temp_283)
        {
            temp_240 = temp_256;
        }
        temp_288 = temp_240;
        temp_289 = temp_288;
        if (temp_284)
        {
            temp_289 = temp_257;
        }
        temp_290 = temp_289;
        temp_291 = temp_290;
        if (temp_285)
        {
            temp_291 = temp_258;
        }
        temp_292 = temp_291;
        temp_293 = floatBitsToInt(temp_292);
        if (temp_283)
        {
            temp_280 = temp_259;
        }
        temp_294 = temp_280;
        temp_295 = 1.0 / temp_292;
        temp_296 = temp_294;
        if (temp_283)
        {
            temp_241 = temp_260;
            temp_242 = temp_261;
        }
        temp_297 = temp_241;
        temp_298 = temp_242;
        temp_299 = temp_297;
        temp_300 = temp_298;
        if (temp_284)
        {
            temp_296 = temp_262;
            temp_299 = temp_263;
            temp_300 = temp_273;
        }
        temp_301 = temp_296;
        temp_302 = temp_299;
        temp_303 = temp_300;
        temp_304 = temp_301;
        temp_305 = temp_302;
        temp_306 = temp_303;
        if (temp_285)
        {
            temp_304 = temp_276;
            temp_305 = temp_277;
            temp_306 = temp_278;
        }
        temp_307 = temp_304;
        temp_308 = temp_305;
        temp_309 = temp_306;
        temp_310 = temp_295 * temp_307;
        temp_311 = texture(fp_t_tcb_22, vec4(temp_310, temp_295 * temp_308, float(int(clamp(uint(max(roundEven(float(temp_281)), 0.0)), 0u, 0xFFFFu))), clamp(temp_295 * temp_309, 0.0, 1.0)));
        temp_312 = temp_281 != 0;
        temp_313 = temp_295;
        temp_314 = temp_310;
        temp_315 = temp_310;
        if (!temp_312)
        {
            temp_293 = -1;
            temp_313 = 0.0;
        }
        temp_316 = temp_293;
        temp_317 = temp_313;
        temp_318 = temp_316;
        temp_319 = temp_317;
        if (!(!temp_312))
        {
            temp_320 = temp_281 + -1;
            temp_321 = temp_320 << 2;
            temp_322 = temp_321 == 0;
            temp_323 = temp_321 == 4;
            temp_324 = temp_321 == 8;
            temp_325 = temp_321 == 12;
            temp_326 = intBitsToFloat(temp_321);
            temp_286 = intBitsToFloat(temp_320);
            temp_287 = temp_324;
            if (temp_322)
            {
                temp_314 = fp_c6.data[65].x;
            }
            temp_327 = temp_314;
            temp_328 = temp_327;
            if (temp_323)
            {
                temp_328 = fp_c6.data[65].y;
            }
            temp_329 = temp_328;
            temp_330 = temp_329;
            if (temp_324)
            {
                temp_330 = fp_c6.data[65].z;
            }
            temp_331 = temp_330;
            temp_332 = temp_331;
            if (temp_325)
            {
                temp_332 = fp_c6.data[65].w;
            }
            temp_333 = temp_332;
            temp_315 = temp_333;
            if (temp_322)
            {
                temp_326 = fp_c3.data[0x315].x;
            }
            temp_334 = temp_326;
            temp_335 = temp_334;
            if (temp_323)
            {
                temp_335 = fp_c3.data[0x315].y;
            }
            temp_336 = temp_335;
            temp_337 = temp_336;
            if (temp_324)
            {
                temp_337 = fp_c3.data[0x315].z;
            }
            temp_338 = temp_337;
            temp_339 = temp_338;
            if (temp_325)
            {
                temp_339 = fp_c3.data[0x315].w;
            }
            temp_340 = temp_339;
            temp_341 = (-(temp_42)) + (-(temp_340));
            temp_318 = !(!(temp_341 < temp_333)) ? temp_320 : -1;
            temp_319 = clamp(temp_341 * (1.0 / temp_333), 0.0, 1.0);
        }
        temp_342 = temp_318;
        temp_343 = temp_319;
        temp_344 = temp_286;
        temp_345 = temp_287;
        temp_346 = temp_315;
        temp_347 = temp_342 != -1;
        temp_348 = clamp(fma((-(temp_42)), fp_c6.data[66].x, (-(fp_c6.data[66].y))), 0.0, 1.0);
        temp_349 = temp_344;
        temp_350 = temp_345;
        temp_351 = temp_346;
        temp_250 = floatBitsToInt(temp_348);
        if (!temp_347)
        {
            temp_349 = temp_311;
        }
        temp_352 = temp_349;
        temp_353 = temp_352;
        if (!(!temp_347))
        {
            temp_354 = min(temp_342, 2) << 4;
            temp_355 = temp_354 == 16;
            temp_356 = temp_354 == 32;
            temp_350 = temp_356;
            if (temp_355)
            {
                temp_265 = temp_257;
            }
            temp_357 = temp_265;
            temp_358 = temp_357;
            if (temp_356)
            {
                temp_358 = temp_258;
            }
            temp_359 = temp_358;
            if (temp_355)
            {
                temp_266 = temp_262;
            }
            temp_360 = temp_266;
            temp_361 = temp_360;
            if (temp_356)
            {
                temp_361 = temp_276;
            }
            temp_362 = temp_361;
            temp_363 = 1.0 / temp_359;
            if (temp_355)
            {
                temp_267 = temp_263;
                temp_268 = temp_273;
            }
            temp_364 = temp_267;
            temp_365 = temp_268;
            temp_366 = temp_364;
            temp_367 = temp_365;
            if (temp_356)
            {
                temp_366 = temp_277;
                temp_367 = temp_278;
            }
            temp_368 = temp_366;
            temp_369 = temp_367;
            temp_370 = texture(fp_t_tcb_22, vec4(temp_363 * temp_362, temp_363 * temp_368, float(int(clamp(uint(max(roundEven(float(temp_342)), 0.0)), 0u, 0xFFFFu))), clamp(temp_363 * temp_369, 0.0, 1.0)));
            temp_353 = fma((-(temp_311)) + temp_370, temp_343, temp_311);
            temp_269 = floatBitsToInt(temp_369);
            temp_270 = floatBitsToInt(temp_368);
            temp_271 = floatBitsToInt(temp_363);
            temp_351 = temp_370;
        }
        temp_371 = temp_353;
        temp_372 = temp_269;
        temp_373 = temp_270;
        temp_374 = temp_271;
        temp_375 = temp_350;
        temp_376 = temp_351;
        temp_254 = max(0.0, (-(fma(temp_348, (-(temp_371)) + 1.0, temp_371))) + 1.0);
        temp_245 = temp_372;
        temp_246 = temp_373;
        temp_249 = temp_374;
        temp_119 = temp_375;
        temp_251 = temp_376;
    }
    temp_377 = temp_254;
    temp_378 = temp_243;
    temp_379 = temp_244;
    temp_380 = temp_245;
    temp_381 = temp_246;
    temp_382 = temp_247;
    temp_383 = temp_248;
    temp_384 = temp_249;
    temp_385 = temp_119;
    temp_386 = temp_250;
    temp_387 = temp_251;
    temp_388 = 0.0 != fp_c6.data[64].w;
    temp_389 = temp_387;
    temp_390 = temp_378;
    temp_391 = temp_379;
    temp_392 = temp_380;
    temp_393 = temp_381;
    temp_394 = temp_382;
    temp_395 = temp_383;
    temp_396 = temp_384;
    temp_397 = temp_385;
    temp_398 = temp_386;
    temp_399 = temp_377;
    temp_400 = temp_382;
    temp_401 = temp_383;
    temp_402 = temp_384;
    temp_403 = temp_377;
    temp_404 = temp_382;
    temp_405 = temp_383;
    temp_406 = temp_384;
    if (!temp_388)
    {
        temp_389 = 1.0;
    }
    temp_407 = temp_389;
    temp_408 = temp_407;
    if (!(!temp_388))
    {
        temp_409 = (min(max(0, int(trunc(log2(max(temp_42 * fp_c3.data[151].x, 1.0)) * 0.693147182 * fp_c3.data[150].w))), -2 + floatBitsToInt(fp_c3.data[149].z) + 1) * floatBitsToInt(fp_c3.data[148].y) + min(max(0, int(trunc(temp_41 * float(floatBitsToInt(fp_c3.data[148].x))))), -2 + floatBitsToInt(fp_c3.data[148].x) + 1) * floatBitsToInt(fp_c3.data[149].y) + min(max(0, int(trunc(temp_38 * float(floatBitsToInt(fp_c3.data[149].y))))), -2 + floatBitsToInt(fp_c3.data[149].y) + 1)) * floatBitsToInt(fp_c3.data[148].w) + floatBitsToInt(fp_c3.data[148].z) << 2;
        temp_409 = floatBitsToInt(readInvocationARB(intBitsToFloat(temp_409), gl_SubGroupInvocationARB & 0xFFFFFFFCu));
        temp_410 = uintBitsToFloat(fp_s0.data[int(uint(temp_409 + 8) >> 2)]);
        temp_411 = floatBitsToInt(temp_410) > 0;
        temp_412 = intBitsToFloat(temp_409);
        if (!temp_411)
        {
            temp_412 = 1.0;
        }
        temp_413 = temp_412;
        temp_414 = temp_413;
        if (!(!temp_411))
        {
            temp_415 = 0;
            temp_416 = undef;
            temp_417 = undef;
            temp_418 = undef;
            temp_419 = 0.0;
            temp_420 = undef;
            temp_421 = temp_377;
            temp_422 = 0;
            temp_423 = 1.0;
            do
            {
                temp_424 = temp_415;
                temp_425 = temp_390;
                temp_426 = temp_391;
                temp_427 = temp_392;
                temp_428 = temp_393;
                temp_429 = temp_394;
                temp_430 = temp_395;
                temp_431 = temp_396;
                temp_432 = temp_397;
                temp_433 = temp_398;
                temp_434 = temp_252;
                temp_435 = temp_416;
                temp_436 = temp_417;
                temp_437 = temp_418;
                temp_438 = temp_419;
                temp_439 = temp_420;
                temp_440 = floatBitsToInt(temp_421);
                temp_441 = temp_422;
                temp_442 = temp_423;
                temp_443 = uintBitsToFloat(fp_s0.data[int(uint(int(fp_s0.data[int(uint(temp_409 + 12) >> 2)]) + floatBitsToInt(fp_c3.data[149].x) + temp_424 << 2) >> 2)]);
                temp_444 = floatBitsToInt(temp_443) * 96;
                temp_445 = temp_444 + 96;
                temp_446 = uintBitsToFloat(fp_s1.data[int(uint(temp_445) >> 2)]);
                temp_447 = uintBitsToFloat(fp_s1.data[int(uint(temp_445 + 8) >> 2)]);
                temp_448 = uintBitsToFloat(fp_s1.data[int(uint(temp_445 + 12) >> 2)]);
                temp_449 = temp_424 + 1;
                temp_450 = temp_444 + 80;
                temp_415 = temp_449;
                temp_451 = temp_432;
                temp_452 = temp_435;
                temp_453 = temp_436;
                temp_454 = temp_437;
                temp_455 = temp_438;
                temp_456 = temp_439;
                temp_457 = temp_433;
                temp_458 = temp_434;
                temp_459 = temp_435;
                temp_460 = temp_436;
                temp_461 = temp_437;
                temp_462 = temp_438;
                temp_463 = temp_439;
                temp_464 = temp_438;
                temp_465 = temp_441;
                temp_466 = intBitsToFloat(temp_440);
                temp_467 = temp_442;
                temp_468 = temp_425;
                temp_469 = temp_426;
                temp_470 = temp_427;
                temp_471 = temp_428;
                temp_472 = temp_429;
                temp_473 = temp_430;
                temp_474 = temp_431;
                temp_475 = temp_432;
                temp_476 = temp_433;
                temp_477 = temp_434;
                temp_478 = temp_435;
                temp_479 = temp_436;
                temp_480 = temp_437;
                temp_481 = temp_438;
                temp_482 = temp_439;
                temp_483 = temp_440;
                temp_484 = intBitsToFloat(temp_441);
                temp_485 = temp_442;
                if (!(int(fp_s1.data[int(uint(temp_444 + 16) >> 2)]) != 202 || !((floatBitsToInt(temp_446) | int(fp_s1.data[int(uint(temp_445 + 4) >> 2)])) != 0)))
                {
                    temp_486 = floatBitsToInt(temp_443) * 96 + 32;
                    temp_487 = temp_486 + 32;
                    temp_488 = uintBitsToFloat(fp_s1.data[int(uint(temp_487 + 12) >> 2)]);
                    temp_489 = temp_486 + 16;
                    temp_490 = uintBitsToFloat(fp_s1.data[int(uint(temp_486 + 4) >> 2)]);
                    temp_491 = uintBitsToFloat(fp_s1.data[int(uint(temp_486 + 8) >> 2)]);
                    temp_492 = uintBitsToFloat(fp_s1.data[int(uint(temp_486 + 12) >> 2)]);
                    temp_493 = temp_488 + fma(temp_221, uintBitsToFloat(fp_s1.data[int(uint(temp_487 + 8) >> 2)]), fma(temp_218, uintBitsToFloat(fp_s1.data[int(uint(temp_487) >> 2)]), temp_220 * uintBitsToFloat(fp_s1.data[int(uint(temp_487 + 4) >> 2)])));
                    temp_494 = fma(temp_218, uintBitsToFloat(fp_s1.data[int(uint(temp_489) >> 2)]), temp_220 * uintBitsToFloat(fp_s1.data[int(uint(temp_489 + 4) >> 2)]));
                    temp_495 = uintBitsToFloat(fp_s1.data[int(uint(temp_489 + 12) >> 2)]) + fma(temp_221, uintBitsToFloat(fp_s1.data[int(uint(temp_489 + 8) >> 2)]), temp_494);
                    temp_496 = temp_492 + fma(temp_221, temp_491, fma(temp_218, uintBitsToFloat(fp_s1.data[int(uint(temp_486) >> 2)]), temp_220 * temp_490));
                    temp_497 = floatBitsToInt(temp_490);
                    temp_498 = floatBitsToInt(temp_491);
                    temp_499 = floatBitsToInt(temp_492);
                    temp_500 = floatBitsToInt(temp_494);
                    temp_501 = floatBitsToInt(temp_496);
                    temp_502 = floatBitsToInt(temp_495);
                    temp_503 = floatBitsToInt(temp_496);
                    temp_504 = floatBitsToInt(temp_495);
                    temp_468 = floatBitsToInt(temp_488);
                    temp_469 = floatBitsToInt(temp_490);
                    temp_470 = floatBitsToInt(temp_491);
                    temp_471 = floatBitsToInt(temp_492);
                    temp_472 = floatBitsToInt(temp_494);
                    temp_473 = floatBitsToInt(temp_496);
                    temp_474 = floatBitsToInt(temp_495);
                    if (!(temp_493 >= 1.0))
                    {
                        temp_505 = uintBitsToFloat(fp_s1.data[int(uint(temp_450) >> 2)]);
                        temp_506 = uintBitsToFloat(fp_s1.data[int(uint(temp_450 + 4) >> 2)]);
                        temp_507 = uintBitsToFloat(fp_s1.data[int(uint(temp_450 + 8) >> 2)]);
                        temp_508 = uintBitsToFloat(fp_s1.data[int(uint(temp_450 + 12) >> 2)]);
                        temp_509 = float(bitfieldExtract(floatBitsToUint(temp_505) >> 2, 0, 2));
                        temp_510 = temp_509 != 1.0;
                        temp_511 = temp_510;
                        temp_512 = floatBitsToInt(temp_508);
                        if (!temp_510)
                        {
                            temp_451 = false;
                        }
                        temp_513 = temp_451;
                        temp_514 = temp_513;
                        if (!(!temp_510))
                        {
                            temp_515 = fma(abs(fma(temp_38, 2.0, -1.0) * fp_c3.data[15].z) * 0.714285731 * (abs(fma(temp_38, 2.0, -1.0) * fp_c3.data[15].z) * 0.714285731), -0.899999976, 0.899999976);
                            temp_516 = (temp_509 + -1.0) * ((-(abs(fma(temp_41, 2.0, -1.0) * fp_c6.data[40].y))) + temp_515);
                            temp_497 = floatBitsToInt(temp_516);
                            temp_498 = floatBitsToInt(temp_515);
                            temp_499 = 0x3F800000;
                            temp_500 = 0x3F666666;
                            temp_514 = temp_516 < 0.0;
                        }
                        temp_517 = temp_497;
                        temp_518 = temp_498;
                        temp_519 = temp_499;
                        temp_520 = temp_500;
                        temp_521 = temp_514;
                        temp_522 = temp_517;
                        temp_523 = temp_518;
                        temp_524 = temp_519;
                        temp_525 = temp_520;
                        temp_526 = temp_521;
                        if (temp_521)
                        {
                            temp_511 = false;
                        }
                        temp_527 = temp_511;
                        temp_528 = bitfieldExtract(floatBitsToUint(temp_447), 0, 4);
                        temp_529 = float(bitfieldExtract(floatBitsToUint(temp_447) >> 4, 0, 12));
                        temp_530 = bitfieldExtract(floatBitsToUint(temp_505), 0, 2);
                        temp_531 = float(bitfieldExtract(floatBitsToUint(temp_505) >> 4, 0, 12));
                        temp_532 = temp_527;
                        temp_533 = temp_527;
                        if (!temp_521)
                        {
                            temp_534 = float(bitfieldExtract(floatBitsToUint(temp_507), 8, 8));
                            temp_535 = int(temp_528) != 2;
                            temp_536 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_508)).y;
                            temp_537 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_506)).x;
                            temp_538 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_508)).x + fp_c3.data[12].w;
                            temp_539 = temp_536 + temp_538;
                            temp_540 = (-(temp_537)) + (-0.0 + unpackHalf2x16(floatBitsToUint(temp_506)).y);
                            temp_541 = sqrt(temp_43) + (-(temp_537));
                            temp_542 = float(bitfieldExtract(floatBitsToUint(temp_507), 16, 8));
                            temp_543 = ((-(temp_534)) + float(bitfieldExtract(floatBitsToUint(temp_507), 0, 8))) * 0.00392156886;
                            temp_544 = 1.0 / ((-(temp_539)) + ((-(temp_536)) + temp_538));
                            temp_545 = ((-(temp_542)) + float(bitfieldExtract(floatBitsToUint(temp_507), 24, 8))) * 0.00392156886;
                            temp_546 = clamp(fma(temp_534, -0.00392156886, (-(temp_493)) + 1.0) * (1.0 / temp_543), 0.0, 1.0) * 0.00392156886;
                            temp_547 = (-(clamp(temp_541 * (1.0 / temp_540), 0.0, 1.0))) + 1.0;
                            temp_548 = (-(clamp(fma(temp_542, -0.00392156886, (-(clamp((temp_65 + (-(temp_539))) * temp_544, 0.0, 1.0))) + 1.0) * (1.0 / temp_545), 0.0, 1.0))) + 1.0;
                            temp_549 = clamp(temp_548 * (temp_547 * (float(bitfieldExtract(floatBitsToUint(temp_505), 24, 8)) * temp_546)), 0.0, 1.0);
                            temp_550 = clamp(temp_547 * (float(bitfieldExtract(floatBitsToUint(temp_505), 16, 8)) * temp_546), 0.0, 1.0);
                            temp_551 = temp_549;
                            temp_552 = temp_543;
                            temp_553 = floatBitsToInt(temp_547);
                            temp_554 = floatBitsToInt(temp_548);
                            temp_555 = floatBitsToInt(temp_541);
                            temp_556 = floatBitsToInt(temp_544);
                            temp_557 = floatBitsToInt(temp_540);
                            temp_558 = floatBitsToInt(temp_545);
                            temp_559 = temp_535;
                            temp_560 = temp_535;
                            temp_512 = floatBitsToInt(temp_547);
                            temp_522 = floatBitsToInt(temp_548);
                            temp_523 = floatBitsToInt(temp_541);
                            temp_524 = floatBitsToInt(temp_544);
                            temp_525 = floatBitsToInt(temp_540);
                            temp_526 = temp_535;
                            temp_457 = floatBitsToInt(temp_545);
                            temp_458 = floatBitsToInt(temp_550);
                            if (!temp_535)
                            {
                                temp_551 = temp_549 * ((-(clamp(sqrt(fma(temp_55 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_448)).y + fp_c3.data[13].w)), temp_55 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_448)).y + fp_c3.data[13].w)), fma(temp_57 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_447)).y + fp_c3.data[11].w)), temp_57 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_447)).y + fp_c3.data[11].w)), (temp_65 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_448)).x + fp_c3.data[12].w))) * (temp_65 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_448)).x + fp_c3.data[12].w)))))) * 3.33333325, 0.0, 1.0))) + 1.0);
                            }
                            temp_561 = temp_551;
                            temp_562 = temp_550 != (-(temp_561));
                            if (!temp_562)
                            {
                                temp_532 = false;
                            }
                            temp_563 = temp_532;
                            temp_533 = temp_563;
                            if (!(!temp_562))
                            {
                                temp_564 = int(temp_530) != 0;
                                if (!temp_564)
                                {
                                    temp_565 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_496, temp_495, temp_493), 0.0);
                                    temp_566 = temp_565;
                                }
                                else
                                {
                                    temp_567 = uint(int(min(uint(int(temp_530) + -1), 3u)) << 2) >> 2;
                                    temp_568 = fp_c1.data[int(temp_567 >> 2)][int(temp_567) & 3];
                                    if (!(floatBitsToInt(temp_568) == 0x37C0))
                                    {
                                        temp_569 = floatBitsToInt(temp_568) == 0x3940;
                                        if (!temp_569)
                                        {
                                            temp_570 = true;
                                        }
                                    }
                                    if (!temp_569)
                                    {
                                        if (!temp_570)
                                        {
                                            temp_571 = fma(temp_531, 3.05250323E-05, temp_495);
                                            temp_572 = fma(temp_531, 3.05250323E-05, temp_496);
                                            temp_573 = fma(temp_531, -3.05250323E-05, temp_496);
                                            temp_574 = fma(temp_531, -3.05250323E-05, temp_495);
                                            temp_575 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_572, temp_571, temp_493), 0.0);
                                            temp_576 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_573, temp_571, temp_493), 0.0);
                                            temp_577 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_572, temp_574, temp_493), 0.0);
                                            temp_578 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_573, temp_574, temp_493), 0.0);
                                            temp_553 = floatBitsToInt(temp_577);
                                            temp_554 = floatBitsToInt(temp_578);
                                            temp_555 = floatBitsToInt(temp_446);
                                            temp_556 = floatBitsToInt(temp_493);
                                            temp_557 = floatBitsToInt(temp_493);
                                            temp_455 = temp_446;
                                            temp_566 = (temp_575 + temp_576 + temp_577 + temp_578) * 0.25;
                                        }
                                    }
                                    if (false || temp_570 || temp_569)
                                    {
                                        if (!temp_570 || temp_569)
                                        {
                                            temp_569 = false;
                                            temp_579 = fma(temp_531, 6.10500647E-05, temp_495);
                                            temp_580 = fma(temp_531, 6.10500647E-05, temp_496);
                                            temp_581 = fma(temp_531, -6.10500647E-05, temp_496);
                                            temp_582 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_496, temp_579, temp_493), 0.0);
                                            temp_583 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_580, temp_579, temp_493), 0.0);
                                            temp_584 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_581, temp_579, temp_493), 0.0);
                                            temp_585 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_580, temp_495, temp_493), 0.0);
                                            temp_586 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_496, temp_495, temp_493), 0.0);
                                            temp_587 = fma(temp_531, -6.10500647E-05, temp_495);
                                            temp_588 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_581, temp_495, temp_493), 0.0);
                                            temp_589 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_580, temp_587, temp_493), 0.0);
                                            temp_590 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_496, temp_587, temp_493), 0.0);
                                            temp_591 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_581, temp_587, temp_493), 0.0);
                                            temp_592 = temp_586 + (temp_583 + temp_582 + temp_584 + temp_585) + temp_588 + temp_589 + temp_590 + temp_591;
                                            temp_553 = floatBitsToInt(temp_587);
                                            temp_554 = floatBitsToInt(temp_495);
                                            temp_555 = floatBitsToInt(temp_446);
                                            temp_556 = floatBitsToInt(temp_493);
                                            temp_557 = floatBitsToInt(temp_493);
                                            temp_558 = floatBitsToInt(temp_493);
                                            temp_452 = floatBitsToInt(temp_583);
                                            temp_453 = floatBitsToInt(temp_592);
                                            temp_454 = floatBitsToInt(temp_585);
                                            temp_455 = temp_446;
                                            temp_566 = temp_592 * 0.111111112;
                                        }
                                        if (false || temp_570)
                                        {
                                            temp_570 = false;
                                            temp_593 = int(temp_530) != 3;
                                            if (temp_593)
                                            {
                                                temp_552 = 0.0;
                                            }
                                            temp_594 = temp_552;
                                            temp_566 = temp_594;
                                            if (!temp_593)
                                            {
                                                temp_595 = fma(temp_531, 9.15751007E-05, temp_495);
                                                temp_596 = fma(temp_531, 9.15751007E-05, temp_496);
                                                temp_597 = fma(temp_531, 3.05250323E-05, temp_496);
                                                temp_598 = fma(temp_531, -3.05250323E-05, temp_496);
                                                temp_599 = fma(temp_531, -9.15751007E-05, temp_496);
                                                temp_600 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_596, temp_595, temp_493), 0.0);
                                                temp_601 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_597, temp_595, temp_493), 0.0);
                                                temp_602 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_598, temp_595, temp_493), 0.0);
                                                temp_603 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_599, temp_595, temp_493), 0.0);
                                                temp_604 = fma(temp_531, 3.05250323E-05, temp_495);
                                                temp_605 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_596, temp_604, temp_493), 0.0);
                                                temp_606 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_597, temp_604, temp_493), 0.0);
                                                temp_607 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_598, temp_604, temp_493), 0.0);
                                                temp_608 = fma(temp_531, -3.05250323E-05, temp_495);
                                                temp_609 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_599, temp_604, temp_493), 0.0);
                                                temp_610 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_596, temp_608, temp_493), 0.0);
                                                temp_611 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_597, temp_608, temp_493), 0.0);
                                                temp_612 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_598, temp_608, temp_493), 0.0);
                                                temp_613 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_599, temp_608, temp_493), 0.0);
                                                temp_614 = fma(temp_531, -9.15751007E-05, temp_495);
                                                temp_615 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_596, temp_614, temp_493), 0.0);
                                                temp_616 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_597, temp_614, temp_493), 0.0);
                                                temp_617 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_598, temp_614, temp_493), 0.0);
                                                temp_618 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_599, temp_614, temp_493), 0.0);
                                                temp_619 = temp_612 + (temp_611 + (temp_607 + (temp_606 + (temp_600 + temp_601 + temp_602 + temp_603 + temp_605)) + temp_609 + temp_610)) + temp_613 + temp_615 + temp_616 + temp_617 + temp_618;
                                                temp_553 = floatBitsToInt(temp_616);
                                                temp_554 = floatBitsToInt(temp_617);
                                                temp_555 = floatBitsToInt(temp_596);
                                                temp_556 = floatBitsToInt(temp_615);
                                                temp_557 = floatBitsToInt(temp_493);
                                                temp_558 = floatBitsToInt(temp_493);
                                                temp_452 = floatBitsToInt(temp_619);
                                                temp_455 = temp_446;
                                                temp_566 = temp_619 * 0.0625;
                                            }
                                        }
                                    }
                                }
                                temp_620 = temp_553;
                                temp_621 = temp_554;
                                temp_622 = temp_555;
                                temp_623 = temp_556;
                                temp_624 = temp_557;
                                temp_625 = temp_558;
                                temp_626 = temp_452;
                                temp_627 = temp_453;
                                temp_628 = temp_454;
                                temp_629 = temp_455;
                                temp_630 = temp_566;
                                temp_631 = temp_629;
                                temp_632 = temp_620;
                                temp_633 = temp_621;
                                temp_634 = temp_622;
                                temp_635 = temp_623;
                                temp_636 = temp_624;
                                temp_637 = temp_625;
                                temp_638 = temp_626;
                                temp_639 = temp_627;
                                temp_640 = temp_628;
                                if (!(!(int(temp_528) >= 2)))
                                {
                                    temp_641 = temp_535;
                                    if (!temp_641)
                                    {
                                        temp_642 = fma(temp_529, 6.10500647E-05, temp_495);
                                        temp_643 = fma(temp_529, 6.10500647E-05, temp_496);
                                        temp_644 = fma(temp_529, -6.10500647E-05, temp_496);
                                        temp_645 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_643, temp_642, temp_493), 0.0);
                                        temp_646 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_496, temp_642, temp_493), 0.0);
                                        temp_647 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_644, temp_642, temp_493), 0.0);
                                        temp_648 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_643, temp_495, temp_493), 0.0);
                                        temp_649 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_496, temp_495, temp_493), 0.0);
                                        temp_650 = fma(temp_529, -6.10500647E-05, temp_495);
                                        temp_651 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_644, temp_495, temp_493), 0.0);
                                        temp_652 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_643, temp_650, temp_493), 0.0);
                                        temp_653 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_496, temp_650, temp_493), 0.0);
                                        temp_654 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_644, temp_650, temp_493), 0.0);
                                        temp_632 = floatBitsToInt(temp_654);
                                        temp_633 = floatBitsToInt(temp_493);
                                        temp_634 = floatBitsToInt(temp_446);
                                        temp_635 = floatBitsToInt(temp_653);
                                        temp_636 = floatBitsToInt(temp_650);
                                        temp_502 = floatBitsToInt(temp_650);
                                        temp_637 = floatBitsToInt(temp_493);
                                        temp_655 = (temp_649 + (temp_645 + temp_646 + temp_647 + temp_648) + temp_651 + temp_652 + temp_653 + temp_654) * 0.111111112;
                                        temp_656 = true;
                                    }
                                }
                                if (!temp_656 || temp_641)
                                {
                                    if (!temp_641)
                                    {
                                        temp_657 = int(temp_528) != 1;
                                        temp_559 = temp_657;
                                        temp_560 = temp_657;
                                    }
                                    if (!temp_657 && !temp_641)
                                    {
                                        if (!temp_564)
                                        {
                                            temp_658 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_496, temp_495, temp_493), 0.0);
                                            temp_655 = temp_658;
                                            temp_656 = true;
                                        }
                                        else
                                        {
                                            temp_659 = uint((int(min(uint(int(temp_530) + -1), 3u)) << 2) + 16) >> 2;
                                            temp_660 = fp_c1.data[int(temp_659 >> 2)][int(temp_659) & 3];
                                            if (!(floatBitsToInt(temp_660) == 0x44A0))
                                            {
                                                temp_661 = floatBitsToInt(temp_660) == 0x4620;
                                                if (!temp_661)
                                                {
                                                    temp_662 = true;
                                                }
                                            }
                                            if (!temp_661)
                                            {
                                                if (!temp_662)
                                                {
                                                    temp_663 = fma(temp_529, 3.05250323E-05, temp_495);
                                                    temp_664 = fma(temp_529, 3.05250323E-05, temp_496);
                                                    temp_665 = fma(temp_529, -3.05250323E-05, temp_495);
                                                    temp_666 = fma(temp_529, -3.05250323E-05, temp_496);
                                                    temp_667 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_664, temp_663, temp_493), 0.0);
                                                    temp_668 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_666, temp_663, temp_493), 0.0);
                                                    temp_669 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_664, temp_665, temp_493), 0.0);
                                                    temp_670 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_666, temp_665, temp_493), 0.0);
                                                    temp_632 = floatBitsToInt(temp_668);
                                                    temp_633 = floatBitsToInt(temp_669);
                                                    temp_634 = floatBitsToInt(temp_446);
                                                    temp_635 = floatBitsToInt(temp_670);
                                                    temp_636 = floatBitsToInt(temp_665);
                                                    temp_501 = floatBitsToInt(temp_666);
                                                    temp_502 = floatBitsToInt(temp_663);
                                                    temp_655 = (temp_667 + temp_668 + temp_669 + temp_670) * 0.25;
                                                    temp_656 = true;
                                                }
                                            }
                                            if (!temp_656 || temp_662 || temp_661)
                                            {
                                                if (!temp_662 || temp_661)
                                                {
                                                    temp_661 = false;
                                                    temp_671 = fma(temp_529, 6.10500647E-05, temp_495);
                                                    temp_672 = fma(temp_529, 6.10500647E-05, temp_496);
                                                    temp_673 = fma(temp_529, -6.10500647E-05, temp_496);
                                                    temp_674 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_672, temp_671, temp_493), 0.0);
                                                    temp_675 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_496, temp_671, temp_493), 0.0);
                                                    temp_676 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_673, temp_671, temp_493), 0.0);
                                                    temp_677 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_672, temp_495, temp_493), 0.0);
                                                    temp_678 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_496, temp_495, temp_493), 0.0);
                                                    temp_679 = fma(temp_529, -6.10500647E-05, temp_495);
                                                    temp_680 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_673, temp_495, temp_493), 0.0);
                                                    temp_681 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_672, temp_679, temp_493), 0.0);
                                                    temp_682 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_496, temp_679, temp_493), 0.0);
                                                    temp_683 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_673, temp_679, temp_493), 0.0);
                                                    temp_632 = floatBitsToInt(temp_683);
                                                    temp_633 = floatBitsToInt(temp_493);
                                                    temp_634 = floatBitsToInt(temp_446);
                                                    temp_635 = floatBitsToInt(temp_682);
                                                    temp_636 = floatBitsToInt(temp_679);
                                                    temp_502 = floatBitsToInt(temp_679);
                                                    temp_637 = floatBitsToInt(temp_493);
                                                    temp_655 = (temp_678 + (temp_674 + temp_675 + temp_676 + temp_677) + temp_680 + temp_681 + temp_682 + temp_683) * 0.111111112;
                                                    temp_656 = true;
                                                }
                                                if (!temp_656 || temp_662)
                                                {
                                                    temp_662 = false;
                                                    temp_684 = int(temp_530) != 3;
                                                    if (temp_684)
                                                    {
                                                        temp_631 = 0.0;
                                                    }
                                                    temp_685 = temp_631;
                                                    temp_655 = temp_685;
                                                    temp_656 = temp_684;
                                                    if (!temp_656)
                                                    {
                                                        temp_686 = fma(temp_529, 9.15751007E-05, temp_495);
                                                        temp_687 = fma(temp_529, 9.15751007E-05, temp_496);
                                                        temp_688 = fma(temp_529, 3.05250323E-05, temp_496);
                                                        temp_689 = fma(temp_529, -3.05250323E-05, temp_496);
                                                        temp_690 = fma(temp_529, -9.15751007E-05, temp_496);
                                                        temp_691 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_687, temp_686, temp_493), 0.0);
                                                        temp_692 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_688, temp_686, temp_493), 0.0);
                                                        temp_693 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_689, temp_686, temp_493), 0.0);
                                                        temp_694 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_690, temp_686, temp_493), 0.0);
                                                        temp_695 = fma(temp_529, 3.05250323E-05, temp_495);
                                                        temp_696 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_687, temp_695, temp_493), 0.0);
                                                        temp_697 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_688, temp_695, temp_493), 0.0);
                                                        temp_698 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_689, temp_695, temp_493), 0.0);
                                                        temp_699 = fma(temp_529, -3.05250323E-05, temp_495);
                                                        temp_700 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_690, temp_695, temp_493), 0.0);
                                                        temp_701 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_688, temp_699, temp_493), 0.0);
                                                        temp_702 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_687, temp_699, temp_493), 0.0);
                                                        temp_703 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_689, temp_699, temp_493), 0.0);
                                                        temp_704 = fma(temp_529, -9.15751007E-05, temp_495);
                                                        temp_705 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_690, temp_699, temp_493), 0.0);
                                                        temp_706 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_687, temp_704, temp_493), 0.0);
                                                        temp_707 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_688, temp_704, temp_493), 0.0);
                                                        temp_708 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_689, temp_704, temp_493), 0.0);
                                                        temp_709 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_446) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_446) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_690, temp_704, temp_493), 0.0);
                                                        temp_710 = temp_701 + (temp_698 + (temp_697 + (temp_691 + temp_692 + temp_693 + temp_694 + temp_696)) + temp_700 + temp_702);
                                                        temp_711 = temp_703 + temp_710 + temp_705;
                                                        temp_712 = temp_711 + temp_706;
                                                        temp_632 = floatBitsToInt(temp_704);
                                                        temp_633 = floatBitsToInt(temp_704);
                                                        temp_634 = floatBitsToInt(temp_712);
                                                        temp_635 = floatBitsToInt(temp_493);
                                                        temp_636 = floatBitsToInt(temp_493);
                                                        temp_501 = floatBitsToInt(temp_446);
                                                        temp_502 = floatBitsToInt(temp_493);
                                                        temp_637 = floatBitsToInt(temp_704);
                                                        temp_638 = floatBitsToInt(temp_700);
                                                        temp_639 = floatBitsToInt(temp_701);
                                                        temp_640 = floatBitsToInt(temp_710);
                                                        temp_456 = floatBitsToInt(temp_711);
                                                        temp_655 = (temp_712 + temp_707 + temp_708 + temp_709) * 0.0625;
                                                        temp_656 = true;
                                                    }
                                                }
                                            }
                                        }
                                    }
                                    else
                                    {
                                        temp_641 = false;
                                        temp_713 = temp_559;
                                        temp_560 = temp_713;
                                        temp_655 = temp_630;
                                    }
                                }
                                temp_656 = false;
                                temp_714 = temp_632;
                                temp_715 = temp_633;
                                temp_716 = temp_634;
                                temp_717 = temp_635;
                                temp_718 = temp_636;
                                temp_719 = temp_501;
                                temp_720 = temp_502;
                                temp_721 = temp_560;
                                temp_722 = temp_637;
                                temp_723 = temp_638;
                                temp_724 = temp_639;
                                temp_725 = temp_640;
                                temp_726 = temp_456;
                                temp_727 = temp_655;
                                temp_728 = ((-(temp_727)) + 1.0) * temp_561;
                                temp_512 = temp_714;
                                temp_522 = temp_715;
                                temp_523 = temp_716;
                                temp_524 = temp_717;
                                temp_525 = temp_718;
                                temp_503 = temp_719;
                                temp_504 = temp_720;
                                temp_526 = temp_721;
                                temp_457 = temp_722;
                                temp_459 = temp_723;
                                temp_460 = temp_724;
                                temp_461 = temp_725;
                                temp_462 = temp_728;
                                temp_463 = temp_726;
                                temp_464 = temp_728;
                                temp_533 = true;
                                temp_465 = floatBitsToInt(temp_550 * ((-(temp_630)) + 1.0));
                            }
                        }
                        temp_729 = temp_512;
                        temp_730 = temp_522;
                        temp_731 = temp_523;
                        temp_732 = temp_524;
                        temp_733 = temp_525;
                        temp_734 = temp_503;
                        temp_735 = temp_504;
                        temp_736 = temp_526;
                        temp_737 = temp_457;
                        temp_738 = temp_458;
                        temp_739 = temp_459;
                        temp_740 = temp_460;
                        temp_741 = temp_461;
                        temp_742 = temp_462;
                        temp_743 = temp_463;
                        temp_744 = temp_464;
                        temp_745 = temp_533;
                        temp_746 = temp_465;
                        temp_468 = temp_729;
                        temp_469 = temp_730;
                        temp_470 = temp_731;
                        temp_471 = temp_732;
                        temp_472 = temp_733;
                        temp_473 = temp_734;
                        temp_474 = temp_735;
                        temp_475 = temp_736;
                        temp_476 = temp_737;
                        temp_477 = temp_738;
                        temp_478 = temp_739;
                        temp_479 = temp_740;
                        temp_480 = temp_741;
                        temp_481 = temp_742;
                        temp_482 = temp_743;
                        temp_484 = intBitsToFloat(temp_746);
                        if (temp_745)
                        {
                            temp_466 = max(intBitsToFloat(temp_440), intBitsToFloat(temp_746));
                            temp_467 = min((-(temp_744)) + 1.0, temp_442);
                        }
                        temp_747 = floatBitsToInt(temp_466);
                        temp_748 = temp_467;
                        temp_483 = temp_747;
                        temp_485 = temp_748;
                    }
                }
                temp_749 = temp_468;
                temp_750 = temp_469;
                temp_751 = temp_470;
                temp_752 = temp_471;
                temp_753 = temp_472;
                temp_754 = temp_473;
                temp_755 = temp_474;
                temp_756 = temp_475;
                temp_757 = temp_476;
                temp_758 = temp_477;
                temp_759 = temp_478;
                temp_760 = temp_479;
                temp_761 = temp_480;
                temp_762 = temp_481;
                temp_763 = temp_482;
                temp_764 = temp_483;
                temp_765 = floatBitsToInt(temp_484);
                temp_766 = temp_485;
                temp_390 = temp_749;
                temp_391 = temp_750;
                temp_392 = temp_751;
                temp_393 = temp_752;
                temp_394 = temp_753;
                temp_395 = temp_754;
                temp_396 = temp_755;
                temp_397 = temp_756;
                temp_398 = temp_757;
                temp_252 = temp_758;
                temp_416 = temp_759;
                temp_417 = temp_760;
                temp_418 = temp_761;
                temp_419 = temp_762;
                temp_420 = temp_763;
                temp_421 = intBitsToFloat(temp_764);
                temp_422 = temp_765;
                temp_423 = temp_766;
                temp_400 = temp_753;
                temp_401 = temp_754;
                temp_402 = temp_755;
                if (temp_449 >= floatBitsToInt(temp_410))
                {
                    temp_767 = true;
                    if (temp_767)
                    {
                        break;
                    }
                }
            }
            while (true);
            temp_767 = false;
            temp_399 = intBitsToFloat(temp_764);
            temp_414 = temp_766;
        }
        temp_768 = temp_399;
        temp_769 = temp_414;
        temp_770 = temp_400;
        temp_771 = temp_401;
        temp_772 = temp_402;
        temp_403 = temp_768;
        temp_408 = temp_769;
        temp_404 = temp_770;
        temp_405 = temp_771;
        temp_406 = temp_772;
    }
    temp_773 = temp_403;
    temp_774 = temp_408;
    temp_775 = temp_404;
    temp_776 = temp_405;
    temp_777 = temp_406;
    temp_778 = 1.0 / (fma(temp_181, fp_c3.data[40].z, fma(temp_180, fp_c3.data[40].x, temp_178 * fp_c3.data[40].y)) + fp_c3.data[40].w);
    temp_779 = 1.0 / (fma(temp_181, fp_c3.data[37].z, fma(temp_180, fp_c3.data[37].x, temp_178 * fp_c3.data[37].y)) + fp_c3.data[37].w);
    temp_780 = texture(fp_t_tcb_26, vec2((fma(temp_181, fp_c3.data[38].z, fma(temp_180, fp_c3.data[38].x, temp_178 * fp_c3.data[38].y)) + fp_c3.data[38].w) * temp_778, (fma(temp_181, fp_c3.data[39].z, fma(temp_180, fp_c3.data[39].x, temp_178 * fp_c3.data[39].y)) + fp_c3.data[39].w) * temp_778)).x;
    temp_781 = texture(fp_t_tcb_24, vec2((fma(temp_181, fp_c3.data[35].z, fma(temp_180, fp_c3.data[35].x, temp_178 * fp_c3.data[35].y)) + fp_c3.data[35].w) * temp_779, (fma(temp_181, fp_c3.data[36].z, fma(temp_180, fp_c3.data[36].x, temp_178 * fp_c3.data[36].y)) + fp_c3.data[36].w) * temp_779)).x;
    temp_782 = (min(max(0, int(trunc(log2(max(temp_42 * fp_c3.data[151].x, 1.0)) * 0.693147182 * fp_c3.data[150].w))), floatBitsToInt(fp_c3.data[149].z) + -1) * floatBitsToInt(fp_c3.data[148].y) + min(max(0, int(trunc(temp_41 * float(floatBitsToInt(fp_c3.data[148].x))))), floatBitsToInt(fp_c3.data[148].x) + -1) * floatBitsToInt(fp_c3.data[149].y) + min(max(0, int(trunc(temp_38 * float(floatBitsToInt(fp_c3.data[149].y))))), floatBitsToInt(fp_c3.data[149].y) + -1)) * floatBitsToInt(fp_c3.data[148].w) + floatBitsToInt(fp_c3.data[148].z) << 2;
    temp_783 = (-(clamp(fma(clamp(0.0 + temp_137, 0.0, 1.0), -0.5, 0.5), 0.0, 1.0))) + 1.0;
    temp_784 = temp_213 * 0.0199999996;
    temp_785 = clamp(0.0 + temp_213, 0.0, 1.0);
    temp_786 = clamp(fma(clamp(((-(temp_42)) + (-(fp_c6.data[61].x))) * fp_c6.data[61].y, 0.0, 1.0) * fp_c3.data[41].x, (-(temp_781)) + 1.0, ((-(temp_780)) + 1.0) * fp_c3.data[41].y), 0.0, 1.0);
    temp_787 = min(int(fp_s0.data[int(uint(temp_782) >> 2)]), floatBitsToInt(fp_c6.data[113].x)) + 1;
    temp_788 = (-(temp_786)) + 1.0;
    temp_789 = temp_787 > 0;
    temp_790 = clamp(0.0 + fma((-(temp_237)), temp_204, fma((-(temp_236)), temp_202, (-(temp_235 * temp_201)))), 0.0, 1.0);
    temp_791 = temp_786;
    temp_792 = temp_788;
    temp_793 = intBitsToFloat(temp_782);
    temp_794 = temp_775;
    temp_795 = temp_776;
    temp_796 = temp_777;
    if (!temp_789)
    {
        temp_791 = 0.0;
        temp_792 = 0.0;
        temp_793 = 0.0;
    }
    temp_797 = temp_791;
    temp_798 = temp_792;
    temp_799 = temp_793;
    temp_800 = temp_797;
    temp_801 = temp_798;
    temp_802 = temp_799;
    if (!(!temp_789))
    {
        temp_803 = 0;
        temp_804 = 0;
        temp_805 = 0.0;
        temp_806 = 0.0;
        temp_807 = 0.0;
        temp_808 = 0.0;
        temp_809 = 0.0;
        temp_810 = 0.0;
        temp_811 = 0.0;
        temp_812 = 0;
        temp_813 = 0;
        temp_814 = 0.0;
        temp_815 = 0;
        temp_816 = 0;
        temp_817 = 0.0;
        temp_818 = 0;
        temp_819 = 0.0;
        temp_820 = 0.0;
        temp_821 = 0.0;
        temp_822 = 0.0;
        temp_823 = 0.0;
        temp_824 = 0.0;
        do
        {
            temp_825 = temp_803;
            temp_826 = temp_804;
            temp_827 = temp_805;
            temp_828 = temp_806;
            temp_829 = temp_807;
            temp_830 = temp_808;
            temp_831 = temp_809;
            temp_832 = temp_810;
            temp_833 = temp_794;
            temp_834 = temp_795;
            temp_835 = temp_796;
            temp_836 = temp_811;
            temp_837 = temp_812;
            temp_838 = temp_813;
            temp_839 = temp_814;
            temp_840 = temp_815;
            temp_841 = temp_816;
            temp_842 = temp_817;
            temp_843 = temp_818;
            temp_844 = temp_819;
            temp_845 = temp_820;
            temp_846 = temp_821;
            temp_847 = temp_822;
            temp_848 = temp_823;
            temp_849 = temp_824;
            temp_850 = temp_825 != 0;
            temp_851 = temp_827;
            temp_852 = temp_826;
            temp_853 = temp_829;
            temp_854 = temp_830;
            temp_855 = temp_831;
            temp_856 = temp_832;
            temp_857 = temp_833;
            temp_858 = temp_834;
            temp_859 = temp_835;
            temp_860 = temp_836;
            temp_861 = intBitsToFloat(temp_837);
            temp_862 = intBitsToFloat(temp_838);
            temp_863 = temp_839;
            temp_864 = intBitsToFloat(temp_840);
            temp_865 = intBitsToFloat(temp_841);
            temp_866 = temp_842;
            temp_867 = intBitsToFloat(temp_843);
            temp_868 = temp_844;
            temp_869 = temp_845;
            temp_870 = temp_846;
            temp_871 = temp_847;
            temp_872 = temp_848;
            temp_873 = temp_849;
            if (!temp_850)
            {
                temp_874 = (-(temp_236)) + (-(fp_c6.data[23].y));
                temp_875 = (-(temp_235)) + (-(fp_c6.data[23].x));
                temp_876 = (-(temp_237)) + (-(fp_c6.data[23].z));
                temp_877 = inversesqrt(fma(temp_876, temp_876, fma(temp_875, temp_875, temp_874 * temp_874)));
                temp_878 = temp_874 * temp_877;
                temp_879 = temp_875 * temp_877;
                temp_880 = temp_876 * temp_877;
                temp_853 = temp_91;
                temp_854 = 1.0;
                temp_855 = clamp(fma(temp_204, temp_880, fma(temp_201, temp_879, temp_202 * temp_878)), 0.0, 1.0);
                temp_856 = clamp(fma(temp_204, (-(fp_c6.data[23].z)), fma(temp_201, (-(fp_c6.data[23].x)), temp_202 * (-(fp_c6.data[23].y)))), 0.0, 1.0);
                temp_881 = 1;
                temp_869 = temp_790;
                temp_870 = clamp(fma(temp_880, (-(fp_c6.data[23].z)), fma(temp_879, (-(fp_c6.data[23].x)), temp_878 * (-(fp_c6.data[23].y)))), 0.0, 1.0);
                temp_882 = clamp(fma(min(min((-(max(temp_219, temp_773))) + 1.0, 1.0), 1.0), temp_788, fp_c7.data[0].z), 0.0, 1.0) * fp_c7.data[0].y;
                temp_883 = temp_89;
                temp_884 = temp_90;
            }
            else
            {
                temp_885 = int(fp_s0.data[int(uint(temp_782 + 4) >> 2)]) + 0x3FFFFFFF + temp_825 + floatBitsToInt(fp_c3.data[149].x) << 2;
                temp_886 = temp_885 + floatBitsToInt(fp_c0.data[81].x);
                temp_887 = uintBitsToFloat(fp_s0.data[int(uint(temp_885) >> 2)]);
                temp_888 = uintBitsToFloat(fp_s1.data[int(uint(floatBitsToInt(temp_887) * 96 + 16) >> 2)]);
                temp_889 = floatBitsToInt(temp_888) != 5;
                temp_890 = intBitsToFloat(floatBitsToInt(fp_c0.data[81].y) + (uint(temp_886) < uint(temp_885) ? 1 : 0));
                temp_891 = intBitsToFloat(temp_886);
                if (!temp_889)
                {
                    temp_890 = temp_827;
                    temp_851 = temp_828;
                    temp_852 = 0;
                    temp_891 = intBitsToFloat(temp_826);
                }
                temp_892 = temp_890;
                temp_893 = temp_851;
                temp_894 = temp_852;
                temp_895 = temp_891;
                temp_881 = temp_894;
                temp_882 = temp_893;
                temp_883 = temp_895;
                temp_884 = temp_892;
                if (!(!temp_889))
                {
                    temp_896 = floatBitsToInt(temp_887) * 96 + 32;
                    temp_897 = temp_896 + 16;
                    temp_898 = temp_896 + 32;
                    temp_899 = temp_896 + 48;
                    temp_900 = uintBitsToFloat(fp_s1.data[int(uint(temp_896 + 64 + 4) >> 2)]);
                    temp_901 = uintBitsToFloat(fp_s1.data[int(uint(temp_896) >> 2)]);
                    temp_902 = uintBitsToFloat(fp_s1.data[int(uint(temp_896 + 4) >> 2)]);
                    temp_903 = uintBitsToFloat(fp_s1.data[int(uint(temp_896 + 8) >> 2)]);
                    temp_904 = uintBitsToFloat(fp_s1.data[int(uint(temp_896 + 12) >> 2)]);
                    temp_905 = uintBitsToFloat(fp_s1.data[int(uint(temp_897) >> 2)]);
                    temp_906 = uintBitsToFloat(fp_s1.data[int(uint(temp_897 + 4) >> 2)]);
                    temp_907 = uintBitsToFloat(fp_s1.data[int(uint(temp_897 + 8) >> 2)]);
                    temp_908 = uintBitsToFloat(fp_s1.data[int(uint(temp_897 + 12) >> 2)]);
                    temp_909 = uintBitsToFloat(fp_s1.data[int(uint(temp_898) >> 2)]);
                    temp_910 = uintBitsToFloat(fp_s1.data[int(uint(temp_898 + 4) >> 2)]);
                    temp_911 = uintBitsToFloat(fp_s1.data[int(uint(temp_898 + 8) >> 2)]);
                    temp_912 = uintBitsToFloat(fp_s1.data[int(uint(temp_898 + 12) >> 2)]);
                    temp_913 = uintBitsToFloat(fp_s1.data[int(uint(temp_899 + 4) >> 2)]);
                    temp_914 = uintBitsToFloat(fp_s1.data[int(uint(temp_899 + 8) >> 2)]);
                    temp_915 = uintBitsToFloat(fp_s1.data[int(uint(temp_899 + 12) >> 2)]);
                    temp_916 = temp_908;
                    temp_917 = temp_912;
                    temp_853 = temp_903;
                    temp_857 = floatBitsToInt(temp_913);
                    temp_858 = floatBitsToInt(temp_914);
                    temp_859 = floatBitsToInt(temp_915);
                    temp_883 = temp_901;
                    temp_884 = temp_902;
                    if (!(floatBitsToInt(temp_888) != 0))
                    {
                        temp_918 = temp_65 + (-(temp_906));
                        temp_919 = temp_57 + (-(temp_905));
                        temp_920 = temp_55 + (-(temp_907));
                        temp_921 = fma(temp_920, temp_920, fma(temp_919, temp_919, temp_918 * temp_918));
                        temp_922 = temp_918 * inversesqrt(temp_921);
                        temp_923 = temp_919 * inversesqrt(temp_921);
                        temp_924 = temp_920 * inversesqrt(temp_921);
                        temp_925 = (-(temp_236)) + (-(temp_922));
                        temp_926 = (-(temp_235)) + (-(temp_923));
                        temp_927 = (-(temp_237)) + (-(temp_924));
                        temp_928 = temp_925 * temp_925;
                        temp_929 = inversesqrt(fma(temp_927, temp_927, fma(temp_926, temp_926, temp_928)));
                        temp_930 = temp_904 * sqrt(temp_921) * (temp_904 * sqrt(temp_921));
                        temp_931 = clamp(fma(temp_204, (-(temp_924)), fma(temp_201, (-(temp_923)), temp_202 * (-(temp_922)))), 0.0, 1.0);
                        temp_932 = temp_925 * temp_929;
                        temp_933 = temp_926 * temp_929;
                        temp_934 = temp_927 * temp_929;
                        temp_935 = fma(temp_201, temp_933, temp_202 * temp_932);
                        temp_936 = clamp(fma((-(temp_930)), temp_930, 1.0), 0.0, 1.0) * clamp(fma((-(temp_930)), temp_930, 1.0), 0.0, 1.0) * (1.0 / fma(temp_911, temp_921, fma(temp_910, sqrt(temp_921), temp_909)));
                        temp_937 = clamp(fma((-(temp_924)), temp_934, fma((-(temp_923)), temp_933, temp_922 * (-(temp_932)))), 0.0, 1.0);
                        temp_938 = clamp(fma(temp_204, temp_934, temp_935), 0.0, 1.0);
                        temp_854 = temp_936;
                        temp_855 = temp_938;
                        temp_856 = temp_931;
                        temp_857 = floatBitsToInt(temp_935);
                        temp_858 = floatBitsToInt(temp_929);
                        temp_859 = floatBitsToInt(temp_928);
                        temp_860 = temp_938;
                        temp_861 = temp_901;
                        temp_862 = temp_902;
                        temp_863 = temp_903;
                        temp_864 = 1.0;
                        temp_865 = temp_790;
                        temp_866 = temp_931;
                        temp_867 = temp_937;
                        temp_868 = temp_936;
                        temp_881 = 1;
                        temp_869 = temp_790;
                        temp_870 = temp_937;
                        temp_882 = 1.0;
                    }
                    else if (!(floatBitsToInt(temp_888) != 1))
                    {
                        temp_939 = temp_65 + (-(temp_906));
                        temp_940 = temp_57 + (-(temp_905));
                        temp_941 = temp_55 + (-(temp_907));
                        temp_942 = fma(temp_941, temp_941, fma(temp_940, temp_940, temp_939 * temp_939));
                        temp_943 = temp_939 * inversesqrt(temp_942);
                        temp_944 = temp_940 * inversesqrt(temp_942);
                        temp_945 = temp_941 * inversesqrt(temp_942);
                        temp_946 = (-(temp_236)) + (-(temp_943));
                        temp_947 = (-(temp_235)) + (-(temp_944));
                        temp_948 = (-(temp_237)) + (-(temp_945));
                        temp_949 = fma(temp_914, temp_945, fma(uintBitsToFloat(fp_s1.data[int(uint(temp_899) >> 2)]), temp_944, temp_913 * temp_943));
                        temp_950 = clamp(sqrt(temp_942) * (1.0 / temp_900), 0.0, 1.0);
                        temp_951 = !(temp_949 < temp_912);
                        temp_952 = inversesqrt(fma(temp_948, temp_948, fma(temp_947, temp_947, temp_946 * temp_946)));
                        temp_953 = temp_950 * temp_950;
                        temp_954 = temp_953 * temp_953;
                        temp_955 = temp_946 * temp_952;
                        temp_956 = temp_947 * temp_952;
                        temp_957 = temp_948 * temp_952;
                        temp_958 = temp_943;
                        temp_959 = temp_954;
                        temp_960 = floatBitsToInt(temp_954);
                        temp_961 = temp_949;
                        if (!temp_951)
                        {
                            temp_958 = 0.0;
                        }
                        temp_962 = temp_958;
                        temp_963 = temp_962;
                        temp_964 = temp_962;
                        if (!(!temp_951))
                        {
                            temp_965 = !(temp_908 < temp_949);
                            if (temp_965)
                            {
                                temp_916 = temp_908 + (-(temp_912));
                                temp_917 = (-(temp_912)) + temp_949;
                            }
                            temp_966 = temp_916;
                            temp_967 = temp_917;
                            temp_968 = temp_962;
                            temp_969 = temp_967;
                            if (temp_965)
                            {
                                temp_968 = 1.0 / temp_966;
                            }
                            temp_970 = temp_968;
                            if (temp_965)
                            {
                                temp_963 = temp_970;
                            }
                            temp_971 = temp_963;
                            temp_972 = temp_971;
                            if (temp_965)
                            {
                                temp_969 = clamp(temp_967 * temp_971, 0.0, 1.0);
                            }
                            temp_973 = temp_969;
                            if (!temp_965)
                            {
                                temp_972 = 1.0;
                            }
                            temp_974 = temp_972;
                            temp_975 = temp_954;
                            temp_976 = temp_974;
                            if (temp_965)
                            {
                                temp_975 = log2(abs(temp_973));
                            }
                            temp_977 = temp_975;
                            if (temp_965)
                            {
                                temp_959 = temp_977;
                            }
                            temp_978 = temp_959;
                            temp_979 = temp_978;
                            if (temp_965)
                            {
                                temp_979 = temp_915 * temp_978;
                            }
                            temp_980 = temp_979;
                            temp_981 = temp_974;
                            temp_960 = floatBitsToInt(temp_980);
                            if (temp_965)
                            {
                                temp_981 = exp2(temp_980);
                            }
                            temp_982 = temp_981;
                            if (temp_965)
                            {
                                temp_976 = temp_982;
                            }
                            temp_983 = temp_976;
                            temp_964 = temp_983;
                        }
                        temp_984 = temp_960;
                        temp_985 = temp_964;
                        temp_986 = temp_985 > 0.0;
                        temp_987 = fma(temp_201, (-(temp_944)), temp_202 * (-(temp_943)));
                        temp_988 = clamp(fma(temp_204, (-(temp_945)), temp_987), 0.0, 1.0);
                        temp_989 = clamp(fma((-(temp_945)), temp_957, fma((-(temp_944)), temp_956, temp_943 * (-(temp_955)))), 0.0, 1.0);
                        temp_990 = clamp(fma(temp_204, temp_957, fma(temp_201, temp_956, temp_202 * temp_955)), 0.0, 1.0);
                        temp_857 = floatBitsToInt(temp_987);
                        temp_858 = temp_984;
                        temp_860 = temp_990;
                        temp_861 = temp_901;
                        temp_862 = temp_902;
                        temp_863 = temp_903;
                        temp_866 = temp_988;
                        temp_867 = temp_989;
                        if (!temp_986)
                        {
                            temp_961 = 0.0;
                        }
                        temp_991 = temp_961;
                        temp_992 = temp_991;
                        if (!(!temp_986))
                        {
                            temp_993 = temp_904 * sqrt(temp_942) * (temp_904 * sqrt(temp_942));
                            temp_992 = clamp(fma((-(temp_993)), temp_993, 1.0), 0.0, 1.0) * clamp(fma((-(temp_993)), temp_993, 1.0), 0.0, 1.0) * (1.0 / fma(temp_911, temp_942, fma(temp_910, sqrt(temp_942), temp_909))) * temp_985;
                        }
                        temp_994 = temp_992;
                        temp_995 = (temp_900 != 0.0 ? temp_953 * temp_954 * fma(temp_950, -6.0, 7.0) : 1.0) * temp_994;
                        temp_854 = temp_995;
                        temp_855 = temp_990;
                        temp_856 = temp_988;
                        temp_864 = 1.0;
                        temp_865 = temp_790;
                        temp_868 = temp_995;
                        temp_881 = 1;
                        temp_869 = temp_790;
                        temp_870 = temp_989;
                        temp_882 = 1.0;
                    }
                    else
                    {
                        temp_996 = temp_238 * temp_238;
                        temp_997 = fma((-(temp_237)), temp_204, fma((-(temp_236)), temp_202, (-(temp_235 * temp_201))));
                        if (!(floatBitsToInt(temp_888) != 2))
                        {
                            temp_998 = temp_65 + (-(temp_906));
                            temp_999 = temp_57 + (-(temp_905));
                            temp_1000 = temp_55 + (-(temp_907));
                            temp_1001 = temp_997 * 2.0;
                            temp_1002 = fma(temp_201, temp_1001, temp_235);
                            temp_1003 = fma(temp_1000, temp_1000, fma(temp_999, temp_999, temp_998 * temp_998));
                            temp_1004 = temp_904 * sqrt(temp_1003) * (temp_904 * sqrt(temp_1003));
                            temp_1005 = sqrt(temp_1003) * inversesqrt(temp_1003);
                            temp_1006 = fma(temp_202, temp_1001, temp_236);
                            temp_1007 = fma(temp_204, temp_1001, temp_237);
                            temp_1008 = temp_999 * temp_1005;
                            temp_1009 = temp_998 * temp_1005;
                            temp_1010 = temp_1000 * temp_1005;
                            temp_1011 = fma((-(temp_1010)), temp_1007, fma((-(temp_1009)), temp_1006, (-(temp_1008 * temp_1002))));
                            temp_1012 = fma(temp_1006, temp_1011, temp_1009);
                            temp_1013 = fma(temp_1002, temp_1011, temp_1008);
                            temp_1014 = fma(temp_1007, temp_1011, temp_1010);
                            temp_1015 = temp_908 * sqrt(temp_1003);
                            temp_1016 = clamp(0.0 + 1.0 / (temp_908 * sqrt(fma(temp_1014, temp_1014, fma(temp_1013, temp_1013, temp_1012 * temp_1012)))), 0.0, 1.0);
                            temp_1017 = fma(temp_1012, temp_1016, (-(temp_1009)));
                            temp_1018 = fma(temp_1013, temp_1016, (-(temp_1008)));
                            temp_1019 = fma(temp_1014, temp_1016, (-(temp_1010)));
                            temp_1020 = inversesqrt(fma(temp_1019, temp_1019, fma(temp_1018, temp_1018, temp_1017 * temp_1017)));
                            temp_1021 = 1.0 / clamp(fma(1.0 / temp_1015, 0.333333343, temp_996), 0.0, 1.0);
                            temp_1022 = temp_1017 * temp_1020;
                            temp_1023 = temp_1018 * temp_1020;
                            temp_1024 = temp_1019 * temp_1020;
                            temp_1025 = (-(temp_236)) + temp_1022;
                            temp_1026 = (-(temp_235)) + temp_1023;
                            temp_1027 = (-(temp_237)) + temp_1024;
                            temp_1028 = temp_1025 * temp_1025;
                            temp_1029 = 1.0 / (max(temp_1015, 1.0) * max(temp_1015, 1.0));
                            temp_1030 = inversesqrt(fma(temp_1027, temp_1027, fma(temp_1026, temp_1026, temp_1028)));
                            temp_1031 = clamp(fma(temp_204, temp_1024, fma(temp_201, temp_1023, temp_202 * temp_1022)), 0.0, 1.0);
                            temp_1032 = temp_1025 * temp_1030;
                            temp_1033 = temp_1026 * temp_1030;
                            temp_1034 = temp_1027 * temp_1030;
                            temp_1035 = clamp(fma((-(temp_1004)), temp_1004, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1004)), temp_1004, 1.0), 0.0, 1.0) * (temp_996 * temp_1021 * (temp_996 * temp_1021) * temp_1029);
                            temp_1036 = clamp(fma(temp_1024, temp_1034, fma(temp_1023, temp_1033, temp_1022 * temp_1032)), 0.0, 1.0);
                            temp_1037 = clamp(fma(temp_204, temp_1034, fma(temp_201, temp_1033, temp_202 * temp_1032)), 0.0, 1.0);
                            temp_854 = temp_1035;
                            temp_855 = temp_1037;
                            temp_856 = temp_1031;
                            temp_857 = floatBitsToInt(temp_1021);
                            temp_858 = floatBitsToInt(temp_1028);
                            temp_859 = floatBitsToInt(temp_1029);
                            temp_860 = temp_1037;
                            temp_861 = temp_901;
                            temp_862 = temp_902;
                            temp_863 = temp_903;
                            temp_864 = 1.0;
                            temp_865 = temp_790;
                            temp_866 = temp_1031;
                            temp_867 = temp_1036;
                            temp_868 = temp_1035;
                            temp_881 = 1;
                            temp_869 = temp_790;
                            temp_870 = temp_1036;
                            temp_882 = 1.0;
                        }
                        else
                        {
                            temp_1038 = uint((int(min(uint(floatBitsToInt(temp_888) + -100), 4u)) << 2) + 32) >> 2;
                            temp_1039 = fp_c1.data[int(temp_1038 >> 2)][int(temp_1038) & 3];
                            if (!(floatBitsToInt(temp_1039) == 0x66E0))
                            {
                                temp_1040 = floatBitsToInt(temp_1039) == 0x6CA0;
                                if (!temp_1040)
                                {
                                    temp_1041 = true;
                                }
                            }
                            if (!temp_1040)
                            {
                                if (!temp_1041)
                                {
                                    temp_1042 = temp_65 + (-(temp_906));
                                    temp_1043 = temp_57 + (-(temp_905));
                                    temp_1044 = temp_55 + (-(temp_907));
                                    temp_1045 = temp_997 * 2.0;
                                    temp_1046 = fma(temp_201, temp_1045, temp_235);
                                    temp_1047 = fma(temp_202, temp_1045, temp_236);
                                    temp_1048 = fma(temp_204, temp_1045, temp_237);
                                    temp_1049 = fma(temp_1044, temp_1044, fma(temp_1043, temp_1043, temp_1042 * temp_1042));
                                    temp_1050 = temp_904 * sqrt(temp_1049) * (temp_904 * sqrt(temp_1049));
                                    temp_1051 = sqrt(temp_1049) * inversesqrt(temp_1049);
                                    temp_1052 = temp_1043 * temp_1051;
                                    temp_1053 = temp_1042 * temp_1051;
                                    temp_1054 = temp_1044 * temp_1051;
                                    temp_1055 = fma((-(temp_1054)), temp_1048, fma((-(temp_1053)), temp_1047, (-(temp_1052 * temp_1046))));
                                    temp_1056 = fma(temp_1047, temp_1055, temp_1053);
                                    temp_1057 = fma(temp_1046, temp_1055, temp_1052);
                                    temp_1058 = fma(temp_1048, temp_1055, temp_1054);
                                    temp_1059 = clamp(0.0 + 1.0 / (temp_908 * sqrt(fma(temp_1058, temp_1058, fma(temp_1057, temp_1057, temp_1056 * temp_1056)))), 0.0, 1.0);
                                    temp_1060 = fma(temp_1056, temp_1059, (-(temp_1053)));
                                    temp_1061 = fma(temp_1057, temp_1059, (-(temp_1052)));
                                    temp_1062 = fma(temp_1058, temp_1059, (-(temp_1054)));
                                    temp_1063 = 1.0 / clamp(fma(1.0 / (temp_908 * sqrt(temp_1049)), 0.333333343, temp_996), 0.0, 1.0);
                                    temp_1064 = inversesqrt(fma(temp_1062, temp_1062, fma(temp_1061, temp_1061, temp_1060 * temp_1060)));
                                    temp_1065 = temp_1060 * temp_1064;
                                    temp_1066 = temp_1061 * temp_1064;
                                    temp_1067 = temp_1062 * temp_1064;
                                    temp_1068 = (-(temp_236)) + temp_1065;
                                    temp_1069 = (-(temp_235)) + temp_1066;
                                    temp_1070 = (-(temp_237)) + temp_1067;
                                    temp_1071 = clamp(fma(temp_204, temp_1067, fma(temp_201, temp_1066, temp_202 * temp_1065)), 0.0, 1.0);
                                    temp_1072 = inversesqrt(fma(temp_1070, temp_1070, fma(temp_1069, temp_1069, temp_1068 * temp_1068)));
                                    temp_1073 = clamp(fma((-(temp_1050)), temp_1050, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1050)), temp_1050, 1.0), 0.0, 1.0) * (temp_996 * temp_1063 * (temp_996 * temp_1063) * (fma(clamp(fma(temp_49, -0.106382981, 0.148936167), 0.0, 1.0), 0.670000017, 0.0299999993) * (1.0 / fma(max((-(temp_900)) + sqrt(temp_1049), 0.00100000005), max((-(temp_900)) + sqrt(temp_1049), 0.00100000005), 1.0))));
                                    temp_1074 = temp_1068 * temp_1072;
                                    temp_1075 = temp_1069 * temp_1072;
                                    temp_1076 = temp_1070 * temp_1072;
                                    temp_1077 = fma(temp_201, temp_1075, temp_202 * temp_1074);
                                    temp_1078 = clamp(fma(temp_1067, temp_1076, fma(temp_1066, temp_1075, temp_1065 * temp_1074)), 0.0, 1.0);
                                    temp_1079 = clamp(fma(temp_204, temp_1076, temp_1077), 0.0, 1.0);
                                    temp_854 = temp_1073;
                                    temp_855 = temp_1079;
                                    temp_856 = temp_1071;
                                    temp_857 = floatBitsToInt(temp_1077);
                                    temp_858 = floatBitsToInt(temp_1072);
                                    temp_859 = floatBitsToInt(temp_1063);
                                    temp_860 = temp_1079;
                                    temp_861 = temp_901;
                                    temp_862 = temp_902;
                                    temp_863 = temp_903;
                                    temp_864 = 1.0;
                                    temp_865 = temp_790;
                                    temp_866 = temp_1071;
                                    temp_867 = temp_1078;
                                    temp_868 = temp_1073;
                                    temp_881 = 1;
                                    temp_869 = temp_790;
                                    temp_870 = temp_1078;
                                    temp_882 = 1.0;
                                }
                            }
                            if (false || temp_1041 || temp_1040)
                            {
                                if (!temp_1041 || temp_1040)
                                {
                                    temp_1040 = false;
                                    temp_853 = 0.0;
                                    temp_854 = 0.0;
                                    temp_855 = 0.0;
                                    temp_856 = 0.0;
                                    temp_860 = 0.0;
                                    temp_861 = 0.0;
                                    temp_862 = 0.0;
                                    temp_863 = 0.0;
                                    temp_864 = 0.0;
                                    temp_865 = 0.0;
                                    temp_866 = 0.0;
                                    temp_867 = 0.0;
                                    temp_868 = 0.0;
                                    temp_881 = 0;
                                    temp_869 = 0.0;
                                    temp_870 = 0.0;
                                    temp_882 = 0.0;
                                    temp_883 = 0.0;
                                    temp_884 = 0.0;
                                }
                                if (false || temp_1041)
                                {
                                    temp_1041 = false;
                                    if (!(!(floatBitsToInt(temp_888) != 103)))
                                    {
                                        temp_853 = temp_839;
                                        temp_854 = temp_844;
                                        temp_855 = temp_836;
                                        temp_856 = temp_842;
                                        temp_881 = 0;
                                        temp_869 = intBitsToFloat(temp_841);
                                        temp_870 = intBitsToFloat(temp_843);
                                        temp_882 = intBitsToFloat(temp_840);
                                        temp_883 = intBitsToFloat(temp_837);
                                        temp_884 = intBitsToFloat(temp_838);
                                    }
                                    else
                                    {
                                        temp_1080 = temp_65 + (-(temp_906));
                                        temp_1081 = temp_57 + (-(temp_905));
                                        temp_1082 = temp_55 + (-(temp_907));
                                        temp_1083 = inversesqrt(fma(temp_1082, temp_1082, fma(temp_1081, temp_1081, temp_1080 * temp_1080)));
                                        temp_1084 = temp_1080 * temp_1083;
                                        temp_1085 = temp_1081 * temp_1083;
                                        temp_1086 = temp_1082 * temp_1083;
                                        temp_1087 = (-(temp_236)) + (-(temp_1084));
                                        temp_1088 = (-(temp_235)) + (-(temp_1085));
                                        temp_1089 = (-(temp_237)) + (-(temp_1086));
                                        temp_1090 = clamp(fma(temp_204, (-(temp_1086)), fma(temp_201, (-(temp_1085)), temp_202 * (-(temp_1084)))), 0.0, 1.0);
                                        temp_1091 = inversesqrt(fma(temp_1089, temp_1089, fma(temp_1088, temp_1088, temp_1087 * temp_1087)));
                                        temp_1092 = temp_1087 * temp_1091;
                                        temp_1093 = temp_1088 * temp_1091;
                                        temp_1094 = temp_1089 * temp_1091;
                                        temp_1095 = clamp(fma((-(temp_1086)), temp_1094, fma((-(temp_1085)), temp_1093, temp_1084 * (-(temp_1092)))), 0.0, 1.0);
                                        temp_1096 = clamp(fma(temp_204, temp_1094, fma(temp_201, temp_1093, temp_202 * temp_1092)), 0.0, 1.0);
                                        temp_854 = 0.0;
                                        temp_855 = temp_1096;
                                        temp_856 = temp_1090;
                                        temp_860 = temp_1096;
                                        temp_861 = temp_901;
                                        temp_862 = temp_902;
                                        temp_863 = temp_903;
                                        temp_864 = 1.0;
                                        temp_865 = temp_790;
                                        temp_866 = temp_1090;
                                        temp_867 = temp_1095;
                                        temp_868 = 0.0;
                                        temp_881 = 1;
                                        temp_869 = temp_790;
                                        temp_870 = temp_1095;
                                        temp_882 = 1.0;
                                    }
                                }
                            }
                        }
                    }
                }
            }
            temp_1097 = temp_853;
            temp_1098 = temp_854;
            temp_1099 = temp_855;
            temp_1100 = temp_856;
            temp_1101 = temp_857;
            temp_1102 = temp_858;
            temp_1103 = temp_859;
            temp_1104 = temp_860;
            temp_1105 = floatBitsToInt(temp_861);
            temp_1106 = floatBitsToInt(temp_862);
            temp_1107 = temp_863;
            temp_1108 = floatBitsToInt(temp_864);
            temp_1109 = floatBitsToInt(temp_865);
            temp_1110 = temp_866;
            temp_1111 = floatBitsToInt(temp_867);
            temp_1112 = temp_868;
            temp_1113 = temp_881;
            temp_1114 = temp_869;
            temp_1115 = temp_870;
            temp_1116 = temp_882;
            temp_1117 = temp_883;
            temp_1118 = temp_884;
            temp_807 = temp_1097;
            temp_808 = temp_1098;
            temp_809 = temp_1099;
            temp_810 = temp_1100;
            temp_796 = temp_1103;
            temp_811 = temp_1104;
            temp_812 = temp_1105;
            temp_813 = temp_1106;
            temp_814 = temp_1107;
            temp_815 = temp_1108;
            temp_816 = temp_1109;
            temp_817 = temp_1110;
            temp_818 = temp_1111;
            temp_819 = temp_1112;
            temp_820 = temp_1114;
            temp_821 = temp_1115;
            temp_1119 = temp_1101;
            temp_1120 = temp_1102;
            if (!(!((temp_1113 & 1) != 0)))
            {
                temp_1121 = temp_238 * temp_238;
                temp_1122 = fma(temp_238, 0.5, 0.5) * fma(temp_238, 0.5, 0.5) * 0.5;
                temp_1123 = (-(temp_1122)) + 1.0;
                temp_1124 = 1.0 / fma(temp_1123, temp_1100, temp_1122);
                temp_1125 = max(0.0, temp_1124 * (1.0 / fma(temp_1123, temp_1114, temp_1122)) * 0.25);
                temp_1126 = temp_1116 * (fma(exp2(fma(temp_1115, -5.55472994, -6.98316002) * temp_1115), (-(temp_784)) + temp_785, temp_784) * (temp_1121 * (1.0 / max(fma(fma(temp_1121 * temp_1121, temp_1099, (-(temp_1099))), temp_1099, 1.0), 9.99999997E-07)) * (temp_1121 * (1.0 / max(fma(fma(temp_1121 * temp_1121, temp_1099, (-(temp_1099))), temp_1099, 1.0), 9.99999997E-07))) * 0.318309873 * temp_1125 * temp_1100) * ((temp_850 ? temp_783 * fma(temp_774, 0.800000012, 0.200000003) : 1.0) * temp_1098));
                temp_1119 = floatBitsToInt(temp_1124);
                temp_1120 = floatBitsToInt(temp_1125);
                temp_871 = fma(temp_1117, temp_1126, temp_847);
                temp_872 = fma(temp_1118, temp_1126, temp_848);
                temp_873 = fma(temp_1097, temp_1126, temp_849);
            }
            temp_1127 = temp_1119;
            temp_1128 = temp_1120;
            temp_1129 = temp_871;
            temp_1130 = temp_872;
            temp_1131 = temp_873;
            temp_1132 = temp_825 + 1;
            temp_803 = temp_1132;
            temp_804 = floatBitsToInt(temp_1117);
            temp_805 = temp_1118;
            temp_806 = temp_1116;
            temp_794 = temp_1127;
            temp_795 = temp_1128;
            temp_822 = temp_1129;
            temp_823 = temp_1130;
            temp_824 = temp_1131;
            if (temp_1132 >= temp_787)
            {
                temp_1133 = true;
                if (temp_1133)
                {
                    break;
                }
            }
        }
        while (true);
        temp_1133 = false;
        temp_800 = temp_1129;
        temp_801 = temp_1130;
        temp_802 = temp_1131;
    }
    temp_1134 = temp_800;
    temp_1135 = temp_801;
    temp_1136 = temp_802;
    temp_1137 = log2(fp_c6.data[95].x);
    temp_1138 = sqrt(temp_43) * temp_46;
    temp_1139 = 1.0 / fp_c6.data[95].z;
    temp_1140 = 1.0 / (((-(temp_1137)) + log2(fp_c6.data[95].y)) * 0.693147182);
    temp_1141 = gl_FragCoord.y * fp_c3.data[18].w;
    temp_1142 = gl_FragCoord.x * fp_c3.data[18].z;
    temp_1143 = 1.0 / max(abs(temp_114), max(abs(temp_113), abs(temp_163)));
    temp_1144 = texture(fp_t_tcb_18, vec3(temp_1142 * fp_c6.data[96].x, temp_1141 * fp_c6.data[96].y, exp2(log2(abs(((-(temp_1137)) + log2(min(max((-(temp_1138)), fp_c6.data[95].x), fp_c6.data[95].y))) * 0.693147182 * temp_1140)) * temp_1139) * fp_c6.data[96].z)).x;
    temp_1145 = textureLod(fp_t_tcb_28, vec3(temp_113 * temp_1143, temp_163 * temp_1143, temp_114 * (-(temp_1143))), temp_238 * fp_c6.data[97].x).xyzw;
    temp_1146 = fma(temp_49, 0.0500000007, 0.899999976) * fma(temp_49, 0.0500000007, 0.899999976) * (fma(temp_49, 0.0500000007, 0.899999976) * fma(temp_49, 0.0500000007, 0.899999976));
    temp_1147 = clamp(0.0 + min(temp_1146 * fma(temp_1146, 1.89499998, -0.168799996), fma(temp_790, fma(temp_790, fma(temp_790, -5.06899977, 8.40400028), -4.85300016), 0.9903)), 0.0, 1.0);
    temp_1148 = fma(fp_c6.data[94].z, fp_c3.data[0].z, fma(fp_c6.data[94].x, fp_c3.data[0].x, fp_c6.data[94].y * fp_c3.data[0].y));
    temp_1149 = fma(fp_c6.data[94].z, fp_c3.data[1].z, fma(fp_c6.data[94].x, fp_c3.data[1].x, fp_c6.data[94].y * fp_c3.data[1].y));
    temp_1150 = fma(fp_c6.data[94].z, fp_c3.data[2].z, fma(fp_c6.data[94].x, fp_c3.data[2].x, fp_c6.data[94].y * fp_c3.data[2].y));
    temp_1151 = clamp((temp_1144 + max(0.0, (-(temp_1138)) + (-(fp_c6.data[95].y)))) * (1.0 / (-(temp_1138))), 0.0, 1.0);
    temp_1152 = fma(min(fma(in_attr14.z, 0.032271646, fma(in_attr14.x, 0.0843181387, in_attr14.y * 0.165476814)) * (1.0 / uintBitsToFloat(fp_s2.data[35])), 1.0) + -1.0, fp_c6.data[68].x, 1.0);
    if (!(0.0 != fp_c6.data[101].z))
    {
        temp_1153 = log2(abs((-(clamp(fma(sqrt(temp_43), fp_c6.data[100].x, (-(fp_c6.data[100].y))), 0.0, 1.0))) + 1.0));
        temp_1154 = clamp(fma(fma(temp_46, temp_1150, fma(temp_45, temp_1148, temp_44 * temp_1149)), -0.5, 0.5), 0.0, 1.0);
        temp_1155 = texture(fp_t_tcb_2A, vec2(fma(sqrt((-(temp_1154)) + 1.0) * 0.636619747, (-(fma(temp_1154, fma(temp_1154, fma(temp_1154, -0.0187292993, 0.0742609948), -0.212114394), 1.57072878))), 1.0), fma(fma(exp2(temp_1153 * fp_c6.data[102].y), (-(fp_c6.data[102].w)) + 1.0, fp_c6.data[102].w), 0.5, 0.5))).xyz;
        temp_1156 = clamp(((-(exp2(temp_1153 * fp_c6.data[102].x))) + 1.0) * fp_c6.data[102].z, 0.0, 1.0);
        temp_1157 = clamp(((-(exp2(log2(abs((-(clamp(fma(sqrt(temp_43), fp_c6.data[101].x, (-(fp_c6.data[101].y))), 0.0, 1.0))) + 1.0)) * fp_c6.data[103].x))) + 1.0) * fma((-(exp2(log2(abs(clamp(0.0 + (-(temp_44)), 0.0, 1.0))) * fp_c6.data[103].z))), fp_c6.data[103].w, 1.0) * fp_c6.data[104].w, 0.0, 1.0);
        temp_1158 = (-(temp_1157)) + 1.0;
        temp_1159 = temp_1156 * temp_1158;
        temp_1160 = fma(temp_1155.x, temp_1159, temp_1157 * fp_c6.data[104].x);
        temp_1161 = fma(temp_1155.y, temp_1159, temp_1157 * fp_c6.data[104].y);
        temp_1162 = fma(temp_1155.z, temp_1159, temp_1157 * fp_c6.data[104].z);
        temp_1163 = temp_1151 * fma((-((-(temp_1156)) + 1.0)), temp_1158, 1.0);
    }
    else
    {
        temp_1164 = fma((-(temp_1149)) + (-(fp_c3.data[1].y)), fp_c6.data[100].z, temp_1149);
        temp_1165 = fma((-(temp_1148)) + (-(fp_c3.data[0].y)), fp_c6.data[100].z, temp_1148);
        temp_1166 = fma((-(temp_1150)) + (-(fp_c3.data[2].y)), fp_c6.data[100].z, temp_1150);
        temp_1167 = inversesqrt(fma(temp_1166, temp_1166, fma(temp_1165, temp_1165, temp_1164 * temp_1164)));
        temp_1168 = fma(temp_46, temp_1166 * temp_1167, fma(temp_45, temp_1165 * temp_1167, temp_44 * (temp_1164 * temp_1167)));
        temp_1169 = clamp(fma(temp_1168, -0.5, 0.5), 0.0, 1.0);
        temp_1170 = texture(fp_t_tcb_2A, vec2(fma(sqrt((-(temp_1169)) + 1.0) * 0.636619747, (-(fma(temp_1169, fma(temp_1169, fma(temp_1169, -0.0187292993, 0.0742609948), -0.212114394), 1.57072878))), 1.0), fma(exp2(log2(abs(fma(clamp(0.0 + temp_236, 0.0, 1.0), 0.5, 0.5))) * fp_c6.data[102].y), 0.5, 0.5))).xyz;
        temp_1171 = 1.0 / fp_c6.data[100].x;
        temp_1172 = (1.0 + fp_c6.data[100].y) * temp_1171;
        temp_1173 = temp_1172 * exp2(exp2(log2(abs(1.0 / max(fp_c6.data[102].x, 0.100000001) * 30.0)) * 0.5) * log2(abs(max(0.0, fma((-(temp_1171)), fp_c6.data[100].y, sqrt(temp_43))) * (1.0 / temp_1172)))) * fma(fma(temp_1168, 0.5, 0.5), -1.0 + fp_c6.data[100].w, 1.0) * (fp_c6.data[102].z * 1.17647052);
        temp_1174 = exp2(temp_1173 * -0.000216404267);
        temp_1175 = temp_1151 * clamp(((-(exp2(log2(abs((-(clamp(fma(sqrt(temp_43), fp_c6.data[101].x, (-(fp_c6.data[101].y))), 0.0, 1.0))) + 1.0)) * fp_c6.data[103].x))) + 1.0) * fma((-(exp2(log2(abs(clamp(0.0 + (-(temp_44)), 0.0, 1.0))) * fp_c6.data[103].z))), fp_c6.data[103].w, 1.0) * fp_c6.data[104].w, 0.0, 1.0);
        temp_1176 = ((-(exp2(temp_1151 * (temp_1173 * -0.000150000007) * 1.44269502))) + 1.0) * 1.33333325;
        temp_1177 = 1.0 / min(max((-(temp_1174)) + 1.0, 9.99999975E-05), 1.0);
        temp_1178 = temp_1177 * temp_1176;
        temp_1179 = temp_1170.y * temp_1178;
        temp_1180 = temp_1170.x * temp_1178;
        temp_1181 = temp_1170.z * temp_1176 * temp_1177;
        temp_1182 = fma(temp_1175, (-(temp_1179)) + fp_c6.data[104].y, temp_1179);
        temp_1183 = fma(temp_1175, (-(temp_1180)) + fp_c6.data[104].x, temp_1180);
        temp_1184 = fma((-(temp_1174)), (-(temp_1175)) + 1.0, 1.0);
        temp_1185 = fma(temp_1175, (-(temp_1181)) + fp_c6.data[104].z, temp_1181);
        temp_1186 = fma(temp_1183, 0.298911989, temp_1182 * 0.586610973);
        temp_1187 = fma(temp_1185, 0.114478, temp_1186);
        temp_1188 = temp_1187 > 5.0;
        temp_1189 = temp_1175;
        temp_1190 = temp_1186;
        temp_1191 = temp_1183;
        temp_1192 = temp_1182;
        temp_1193 = temp_1185;
        if (!temp_1188)
        {
            temp_1189 = temp_1184;
        }
        temp_1194 = temp_1189;
        temp_1195 = temp_1194;
        if (!(!temp_1188))
        {
            temp_1196 = temp_1187 + -5.0;
            temp_1197 = abs(temp_1196) > 1.0;
            if (!temp_1197)
            {
                temp_1190 = -0.0 + abs(temp_1196);
            }
            temp_1198 = temp_1190;
            temp_1199 = temp_1198;
            temp_1200 = temp_1198;
            if (temp_1197)
            {
                temp_1199 = 1.0 / abs(temp_1196);
            }
            temp_1201 = temp_1199;
            if (temp_1197)
            {
                temp_1200 = temp_1201;
            }
            temp_1202 = temp_1200;
            temp_1203 = temp_1202 * temp_1202;
            temp_1204 = fma(temp_1203 * fma(temp_1203, fma(temp_1203, -0.823362947, -5.67486715), -6.5655551) * temp_1202, 1.0 / fma(temp_1203, fma(temp_1203, temp_1203 + 11.3353882, 28.8424683), 19.6966705), temp_1202);
            temp_1205 = floatBitsToInt(temp_1204);
            temp_1195 = temp_1184;
            if (temp_1197)
            {
                temp_1205 = floatBitsToInt((-(temp_1204)) + 1.57079637);
            }
            temp_1206 = temp_1205;
            temp_1207 = intBitsToFloat(temp_1206);
            if (!(!(abs(temp_1196) <= intBitsToFloat(0x7F800000))))
            {
                temp_1207 = intBitsToFloat(floatBitsToInt(temp_1196) & 0x80000000 | temp_1206);
            }
            temp_1208 = temp_1207;
            temp_1209 = (temp_1208 + 5.0) * (1.0 / temp_1187);
            temp_1191 = temp_1183 * temp_1209;
            temp_1192 = temp_1182 * temp_1209;
            temp_1193 = temp_1185 * temp_1209;
        }
        temp_1210 = temp_1191;
        temp_1211 = temp_1192;
        temp_1212 = temp_1193;
        temp_1213 = temp_1195;
        temp_1160 = temp_1210;
        temp_1161 = temp_1211;
        temp_1162 = temp_1212;
        temp_1163 = temp_1213;
    }
    temp_1214 = temp_1160;
    temp_1215 = temp_1161;
    temp_1216 = temp_1162;
    temp_1217 = temp_1163;
    temp_1218 = fma(fp_c4.data[4].z, fp_c3.data[2].z, fma(fp_c4.data[4].x, fp_c3.data[2].x, fp_c4.data[4].y * fp_c3.data[2].y)) + fp_c3.data[2].w + fma(in_attr3.z, fp_c3.data[2].z, fma(in_attr3.x, fp_c3.data[2].x, in_attr3.y * fp_c3.data[2].y));
    temp_1219 = clamp(0.0 + temp_1141, 0.0, 1.0) * fp_c6.data[96].y;
    temp_1220 = clamp(0.0 + temp_1142, 0.0, 1.0) * fp_c6.data[96].x;
    temp_1221 = exp2(log2(abs(((-(temp_1137)) + log2(min(max((-(temp_1218)), fp_c6.data[95].x), fp_c6.data[95].y))) * 0.693147182 * temp_1140)) * temp_1139) * fp_c6.data[96].z;
    temp_1222 = texture(fp_t_tcb_16, vec3(temp_1220, temp_1219, temp_1221)).xyz;
    temp_1223 = texture(fp_t_tcb_14, vec3(temp_1220, temp_1219, temp_1221)).xyz;
    temp_1224 = texture(fp_t_tcb_1E, vec2(temp_1142, temp_1141)).xyzw;
    temp_1225 = temp_1224.w;
    temp_1226 = log2(abs(temp_1145.w));
    temp_1227 = temp_783 * temp_774 * fp_c7.data[2].y;
    temp_1228 = temp_61 != 0.0;
    temp_1229 = temp_1226;
    if (temp_1228)
    {
        temp_1229 = 1.0;
    }
    temp_1230 = temp_1229;
    temp_1231 = fma(temp_784, (-(temp_1147)) + clamp(fma(temp_790, fma(temp_790, 0.193900004, fma(temp_1146, 1.40400004, -0.522800028)), fma(temp_1146, fma(temp_1146, fma(temp_1146, 2.66100001, -3.60299993), 1.699), 0.604499996)), 0.0, 1.0), temp_785 * temp_1147) * (exp2(temp_1226 * fp_c3.data[64].y) * fp_c3.data[64].x);
    temp_1232 = clamp(temp_1218 * (-(1.0 / fp_c6.data[95].x)), 0.0, 1.0);
    temp_1233 = fma(fma(temp_216, temp_211, temp_234), fp_c5.data[26].z, fma(temp_1152, temp_1145.x * temp_1231 * temp_1227, temp_1134));
    temp_1234 = fma(fma(temp_216, temp_169 * fp_c5.data[8].y, temp_234), fp_c5.data[26].z, fma(temp_1152, temp_1145.y * temp_1231 * temp_1227, temp_1135));
    temp_1235 = fma(fma(temp_216, temp_168.z * fp_c5.data[8].z, temp_234), fp_c5.data[26].z, fma(temp_1152, temp_1145.z * temp_1231 * temp_1227, temp_1136));
    temp_1236 = fma((-(temp_1233)) + temp_1214, temp_1217, temp_1233);
    temp_1237 = fma((-(temp_1234)) + temp_1215, temp_1217, temp_1234);
    temp_1238 = fma((-(temp_1235)) + temp_1216, temp_1217, temp_1235);
    temp_1239 = temp_1230;
    if (!temp_1228)
    {
        temp_1239 = (-(clamp(fma(temp_1238, 0.114478, fma(temp_1236, 0.298911989, temp_1237 * 0.586610973)) * 0.100000001, 0.0, 1.0))) + 1.0;
    }
    temp_1240 = temp_1239;
    out_attr0.x = fma(fma((-(temp_1236)) + fma(temp_1236, exp2((-(temp_1222.x * temp_1232))), temp_1223.x * temp_1232), temp_1240, temp_1236), temp_1225, temp_1224.x);
    out_attr0.y = fma(fma((-(temp_1237)) + fma(temp_1237, exp2((-(temp_1222.y * temp_1232))), temp_1223.y * temp_1232), temp_1240, temp_1237), temp_1225, temp_1224.y);
    out_attr0.z = fma(fma((-(temp_1238)) + fma(temp_1238, exp2((-(temp_1222.z * temp_1232))), temp_1223.z * temp_1232), temp_1240, temp_1238), temp_1225, temp_1224.z);
    out_attr0.w = fp_c5.data[26].w * fp_c4.data[6].x;
    return;
}
