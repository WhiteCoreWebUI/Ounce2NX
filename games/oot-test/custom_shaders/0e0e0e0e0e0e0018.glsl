// Replacement for Zelda's pixel shader 24c26a632b44c214, one of the Model shaders with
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

layout (binding = 5, std140) uniform _fp_c4
{
    precise vec4 data[4096];
} fp_c4;

layout (binding = 6, std140) uniform _fp_c5
{
    precise vec4 data[4096];
} fp_c5;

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

layout (binding = 0) uniform sampler2D fp_t_tcb_8;
layout (binding = 1) uniform sampler2D fp_t_tcb_10;
layout (binding = 2) uniform sampler2D fp_t_tcb_E;
layout (binding = 3) uniform sampler2D fp_t_tcb_2E;
layout (binding = 4) uniform sampler2D fp_t_tcb_A;
layout (binding = 5) uniform sampler2D fp_t_tcb_2A;
layout (binding = 6) uniform sampler2D fp_t_tcb_2C;
layout (binding = 7) uniform sampler2DArrayShadow fp_t_tcb_20;
layout (binding = 8) uniform sampler2D fp_t_tcb_24;
layout (binding = 9) uniform sampler2D fp_t_tcb_22;
layout (binding = 10) uniform sampler3D fp_t_tcb_16;
layout (binding = 11) uniform samplerCube fp_t_tcb_26;
layout (binding = 12) uniform sampler2D fp_t_tcb_28;
layout (binding = 13) uniform sampler3D fp_t_tcb_14;
layout (binding = 14) uniform sampler3D fp_t_tcb_12;
layout (binding = 15) uniform sampler2D fp_t_tcb_1C;
layout (location = 2) in vec4 in_attr2;
layout (location = 3) in vec4 in_attr3;
layout (location = 4) in vec4 in_attr4;
layout (location = 5) in vec4 in_attr5;
layout (location = 6) in vec4 in_attr6;
layout (location = 7) in vec4 in_attr7;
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
    precise float temp_9;
    precise float temp_10;
    precise float temp_11;
    precise float temp_12;
    precise vec2 temp_13;
    precise float temp_14;
    precise vec2 temp_15;
    precise float temp_16;
    precise vec2 temp_17;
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
    precise float temp_35;
    precise float temp_36;
    precise float temp_37;
    precise float temp_38;
    precise vec4 temp_39;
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
    precise float temp_60;
    precise float temp_61;
    precise float temp_62;
    precise float temp_63;
    precise float temp_64;
    precise float temp_65;
    precise float temp_66;
    precise float temp_67;
    precise float temp_68;
    precise float temp_69;
    precise float temp_70;
    precise float temp_71;
    precise float temp_72;
    bool temp_73;
    precise float temp_74;
    precise float temp_75;
    bool temp_76;
    int temp_77;
    int temp_78;
    bool temp_79;
    precise float temp_80;
    precise float temp_81;
    precise float temp_82;
    precise float temp_83;
    bool temp_84;
    int temp_85;
    int temp_86;
    int temp_87;
    bool temp_88;
    int temp_89;
    precise float temp_90;
    bool temp_91;
    int temp_92;
    precise float temp_93;
    precise float temp_94;
    precise float temp_95;
    precise float temp_96;
    precise float temp_97;
    precise float temp_98;
    precise float temp_99;
    precise float temp_100;
    int temp_101;
    int temp_102;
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
    int temp_123;
    int temp_124;
    precise float temp_125;
    int temp_126;
    int temp_127;
    precise float temp_128;
    precise float temp_129;
    precise float temp_130;
    precise float temp_131;
    precise float temp_132;
    precise float temp_133;
    int temp_134;
    int temp_135;
    int temp_136;
    int temp_137;
    precise float temp_138;
    precise float temp_139;
    int temp_140;
    int temp_141;
    precise float temp_142;
    precise float temp_143;
    int temp_144;
    int temp_145;
    precise float temp_146;
    precise float temp_147;
    precise vec3 temp_148;
    precise float temp_149;
    precise float temp_150;
    precise vec3 temp_151;
    precise float temp_152;
    precise float temp_153;
    precise float temp_154;
    precise float temp_155;
    precise float temp_156;
    precise float temp_157;
    precise float temp_158;
    precise float temp_159;
    precise float temp_160;
    precise float temp_161;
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
    bool temp_209;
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
    precise float temp_223;
    precise float temp_224;
    precise float temp_225;
    precise float temp_226;
    int temp_227;
    int temp_228;
    int temp_229;
    int temp_230;
    int temp_231;
    int temp_232;
    int temp_233;
    int temp_234;
    precise float temp_235;
    int temp_236;
    int temp_237;
    precise float temp_238;
    precise float temp_239;
    bool temp_240;
    precise float temp_241;
    precise float temp_242;
    precise float temp_243;
    precise float temp_244;
    precise float temp_245;
    precise float temp_246;
    precise float temp_247;
    precise float temp_248;
    int temp_249;
    precise float temp_250;
    precise float temp_251;
    precise float temp_252;
    precise float temp_253;
    int temp_254;
    int temp_255;
    int temp_256;
    int temp_257;
    precise float temp_258;
    int temp_259;
    int temp_260;
    precise float temp_261;
    precise float temp_262;
    precise float temp_263;
    int temp_264;
    precise float temp_265;
    int temp_266;
    int temp_267;
    bool temp_268;
    bool temp_269;
    bool temp_270;
    precise float temp_271;
    bool temp_272;
    precise float temp_273;
    precise float temp_274;
    precise float temp_275;
    precise float temp_276;
    precise float temp_277;
    int temp_278;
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
    bool temp_297;
    precise float temp_298;
    precise float temp_299;
    precise float temp_300;
    int temp_301;
    precise float temp_302;
    int temp_303;
    precise float temp_304;
    int temp_305;
    int temp_306;
    bool temp_307;
    bool temp_308;
    bool temp_309;
    bool temp_310;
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
    int temp_327;
    precise float temp_328;
    precise float temp_329;
    bool temp_330;
    precise float temp_331;
    bool temp_332;
    precise float temp_333;
    precise float temp_334;
    bool temp_335;
    precise float temp_336;
    precise float temp_337;
    precise float temp_338;
    int temp_339;
    bool temp_340;
    bool temp_341;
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
    int temp_357;
    int temp_358;
    bool temp_359;
    precise float temp_360;
    int temp_361;
    precise float temp_362;
    int temp_363;
    int temp_364;
    int temp_365;
    int temp_366;
    int temp_367;
    int temp_368;
    int temp_369;
    bool temp_370;
    int temp_371;
    precise float temp_372;
    int temp_373;
    bool temp_374;
    precise float temp_375;
    int temp_376;
    int temp_377;
    int temp_378;
    int temp_379;
    int temp_380;
    int temp_381;
    int temp_382;
    bool temp_383;
    int temp_384;
    int temp_385;
    precise float temp_386;
    int temp_387;
    int temp_388;
    int temp_389;
    int temp_390;
    precise float temp_391;
    int temp_392;
    int temp_393;
    int temp_394;
    int temp_395;
    precise float temp_396;
    precise float temp_397;
    int temp_398;
    precise float temp_399;
    bool temp_400;
    precise float temp_401;
    precise float temp_402;
    precise float temp_403;
    int temp_404;
    int temp_405;
    int temp_406;
    int temp_407;
    precise float temp_408;
    int temp_409;
    precise float temp_410;
    int temp_411;
    precise float temp_412;
    int temp_413;
    int temp_414;
    int temp_415;
    int temp_416;
    int temp_417;
    int temp_418;
    int temp_419;
    int temp_420;
    bool temp_421;
    int temp_422;
    int temp_423;
    int temp_424;
    int temp_425;
    int temp_426;
    precise float temp_427;
    int temp_428;
    int temp_429;
    int temp_430;
    precise float temp_431;
    int temp_432;
    precise float temp_433;
    int temp_434;
    int temp_435;
    precise float temp_436;
    precise float temp_437;
    precise float temp_438;
    int temp_439;
    int temp_440;
    bool temp_441;
    int temp_442;
    int temp_443;
    int temp_444;
    precise float temp_445;
    int temp_446;
    int temp_447;
    int temp_448;
    int temp_449;
    int temp_450;
    int temp_451;
    precise float temp_452;
    int temp_453;
    precise float temp_454;
    int temp_455;
    precise float temp_456;
    precise float temp_457;
    int temp_458;
    int temp_459;
    int temp_460;
    int temp_461;
    int temp_462;
    int temp_463;
    int temp_464;
    bool temp_465;
    int temp_466;
    int temp_467;
    int temp_468;
    int temp_469;
    int temp_470;
    precise float temp_471;
    int temp_472;
    int temp_473;
    precise float temp_474;
    precise float temp_475;
    int temp_476;
    int temp_477;
    int temp_478;
    precise float temp_479;
    int temp_480;
    precise float temp_481;
    precise float temp_482;
    precise float temp_483;
    precise float temp_484;
    precise float temp_485;
    precise float temp_486;
    precise float temp_487;
    precise float temp_488;
    int temp_489;
    int temp_490;
    int temp_491;
    int temp_492;
    int temp_493;
    int temp_494;
    int temp_495;
    int temp_496;
    int temp_497;
    precise float temp_498;
    precise float temp_499;
    precise float temp_500;
    precise float temp_501;
    precise float temp_502;
    bool temp_503;
    bool temp_504;
    int temp_505;
    bool temp_506;
    bool temp_507;
    precise float temp_508;
    precise float temp_509;
    int temp_510;
    int temp_511;
    int temp_512;
    bool temp_513;
    int temp_514;
    int temp_515;
    int temp_516;
    int temp_517;
    bool temp_518;
    int temp_519;
    bool temp_520;
    uint temp_521;
    precise float temp_522;
    uint temp_523;
    precise float temp_524;
    bool temp_525;
    bool temp_526;
    precise float temp_527;
    bool temp_528;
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
    int temp_547;
    int temp_548;
    int temp_549;
    int temp_550;
    int temp_551;
    int temp_552;
    int temp_553;
    bool temp_554;
    bool temp_555;
    precise float temp_556;
    bool temp_557;
    bool temp_558;
    bool temp_559;
    precise float temp_560;
    precise float temp_561;
    uint temp_562;
    precise float temp_563;
    bool temp_564;
    bool temp_565;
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
    bool temp_588;
    precise float temp_589;
    precise float temp_590;
    precise float temp_591;
    precise float temp_592;
    precise float temp_593;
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
    int temp_615;
    int temp_616;
    int temp_617;
    int temp_618;
    int temp_619;
    int temp_620;
    int temp_621;
    int temp_622;
    int temp_623;
    precise float temp_624;
    precise float temp_625;
    int temp_626;
    precise float temp_627;
    int temp_628;
    int temp_629;
    int temp_630;
    int temp_631;
    int temp_632;
    int temp_633;
    int temp_634;
    int temp_635;
    int temp_636;
    int temp_637;
    bool temp_638;
    precise float temp_639;
    precise float temp_640;
    precise float temp_641;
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
    bool temp_653;
    bool temp_654;
    precise float temp_655;
    uint temp_656;
    precise float temp_657;
    bool temp_658;
    bool temp_659;
    precise float temp_660;
    precise float temp_661;
    precise float temp_662;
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
    bool temp_681;
    precise float temp_682;
    precise float temp_683;
    precise float temp_684;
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
    bool temp_710;
    int temp_711;
    int temp_712;
    int temp_713;
    int temp_714;
    int temp_715;
    int temp_716;
    int temp_717;
    bool temp_718;
    int temp_719;
    int temp_720;
    int temp_721;
    int temp_722;
    int temp_723;
    precise float temp_724;
    int temp_725;
    precise float temp_726;
    int temp_727;
    int temp_728;
    int temp_729;
    int temp_730;
    int temp_731;
    int temp_732;
    int temp_733;
    bool temp_734;
    int temp_735;
    int temp_736;
    int temp_737;
    int temp_738;
    int temp_739;
    precise float temp_740;
    int temp_741;
    precise float temp_742;
    bool temp_743;
    int temp_744;
    int temp_745;
    int temp_746;
    precise float temp_747;
    int temp_748;
    int temp_749;
    int temp_750;
    int temp_751;
    int temp_752;
    int temp_753;
    int temp_754;
    bool temp_755;
    int temp_756;
    int temp_757;
    int temp_758;
    int temp_759;
    int temp_760;
    precise float temp_761;
    int temp_762;
    int temp_763;
    int temp_764;
    precise float temp_765;
    int temp_766;
    bool temp_767;
    precise float temp_768;
    precise float temp_769;
    int temp_770;
    int temp_771;
    int temp_772;
    int temp_773;
    precise float temp_774;
    precise float temp_775;
    int temp_776;
    int temp_777;
    int temp_778;
    int temp_779;
    precise float temp_780;
    precise float temp_781;
    precise float temp_782;
    precise float temp_783;
    int temp_784;
    precise float temp_785;
    precise float temp_786;
    precise float temp_787;
    precise float temp_788;
    int temp_789;
    precise float temp_790;
    bool temp_791;
    precise float temp_792;
    precise float temp_793;
    precise float temp_794;
    precise float temp_795;
    int temp_796;
    int temp_797;
    int temp_798;
    int temp_799;
    precise float temp_800;
    precise float temp_801;
    precise float temp_802;
    precise float temp_803;
    precise float temp_804;
    precise float temp_805;
    int temp_806;
    int temp_807;
    precise float temp_808;
    precise float temp_809;
    precise float temp_810;
    precise float temp_811;
    precise float temp_812;
    precise float temp_813;
    precise float temp_814;
    int temp_815;
    int temp_816;
    precise float temp_817;
    int temp_818;
    int temp_819;
    precise float temp_820;
    int temp_821;
    precise float temp_822;
    precise float temp_823;
    precise float temp_824;
    precise float temp_825;
    precise float temp_826;
    precise float temp_827;
    int temp_828;
    int temp_829;
    precise float temp_830;
    precise float temp_831;
    precise float temp_832;
    precise float temp_833;
    precise float temp_834;
    precise float temp_835;
    int temp_836;
    int temp_837;
    int temp_838;
    precise float temp_839;
    int temp_840;
    int temp_841;
    precise float temp_842;
    int temp_843;
    int temp_844;
    precise float temp_845;
    int temp_846;
    precise float temp_847;
    precise float temp_848;
    precise float temp_849;
    precise float temp_850;
    precise float temp_851;
    precise float temp_852;
    int temp_853;
    bool temp_854;
    precise float temp_855;
    int temp_856;
    precise float temp_857;
    precise float temp_858;
    precise float temp_859;
    precise float temp_860;
    int temp_861;
    int temp_862;
    int temp_863;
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
    int temp_875;
    precise float temp_876;
    precise float temp_877;
    precise float temp_878;
    precise float temp_879;
    precise float temp_880;
    precise float temp_881;
    precise float temp_882;
    precise float temp_883;
    precise float temp_884;
    precise float temp_885;
    int temp_886;
    precise float temp_887;
    precise float temp_888;
    precise float temp_889;
    int temp_890;
    int temp_891;
    precise float temp_892;
    precise float temp_893;
    bool temp_894;
    precise float temp_895;
    precise float temp_896;
    precise float temp_897;
    precise float temp_898;
    int temp_899;
    precise float temp_900;
    int temp_901;
    int temp_902;
    int temp_903;
    int temp_904;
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
    precise float temp_951;
    precise float temp_952;
    precise float temp_953;
    precise float temp_954;
    precise float temp_955;
    precise float temp_956;
    bool temp_957;
    precise float temp_958;
    precise float temp_959;
    precise float temp_960;
    precise float temp_961;
    precise float temp_962;
    precise float temp_963;
    precise float temp_964;
    precise float temp_965;
    int temp_966;
    precise float temp_967;
    precise float temp_968;
    precise float temp_969;
    precise float temp_970;
    bool temp_971;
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
    precise float temp_984;
    precise float temp_985;
    precise float temp_986;
    precise float temp_987;
    precise float temp_988;
    precise float temp_989;
    int temp_990;
    precise float temp_991;
    bool temp_992;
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
    precise float temp_1038;
    precise float temp_1039;
    precise float temp_1040;
    precise float temp_1041;
    precise float temp_1042;
    precise float temp_1043;
    precise float temp_1044;
    precise float temp_1045;
    int temp_1046;
    uint temp_1047;
    precise float temp_1048;
    bool temp_1049;
    bool temp_1050;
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
    precise float temp_1101;
    precise float temp_1102;
    precise float temp_1103;
    precise float temp_1104;
    precise float temp_1105;
    precise float temp_1106;
    precise float temp_1107;
    precise float temp_1108;
    precise float temp_1109;
    int temp_1110;
    int temp_1111;
    int temp_1112;
    precise float temp_1113;
    int temp_1114;
    int temp_1115;
    precise float temp_1116;
    int temp_1117;
    int temp_1118;
    precise float temp_1119;
    int temp_1120;
    precise float temp_1121;
    int temp_1122;
    precise float temp_1123;
    precise float temp_1124;
    precise float temp_1125;
    precise float temp_1126;
    precise float temp_1127;
    int temp_1128;
    int temp_1129;
    int temp_1130;
    int temp_1131;
    precise float temp_1132;
    precise float temp_1133;
    precise float temp_1134;
    precise float temp_1135;
    int temp_1136;
    precise float temp_1137;
    precise float temp_1138;
    int temp_1139;
    int temp_1140;
    precise float temp_1141;
    precise float temp_1142;
    precise float temp_1143;
    int temp_1144;
    int temp_1145;
    bool temp_1146;
    precise float temp_1147;
    precise float temp_1148;
    precise float temp_1149;
    precise float temp_1150;
    precise float temp_1151;
    precise float temp_1152;
    precise float temp_1153;
    precise float temp_1154;
    precise float temp_1155;
    precise float temp_1156;
    precise float temp_1157;
    precise vec4 temp_1158;
    precise float temp_1159;
    precise float temp_1160;
    precise float temp_1161;
    precise float temp_1162;
    precise float temp_1163;
    precise float temp_1164;
    precise float temp_1165;
    precise float temp_1166;
    precise float temp_1167;
    precise vec3 temp_1168;
    precise float temp_1169;
    precise float temp_1170;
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
    precise vec3 temp_1183;
    precise float temp_1184;
    precise float temp_1185;
    precise float temp_1186;
    precise float temp_1187;
    precise float temp_1188;
    precise float temp_1189;
    precise float temp_1190;
    precise float temp_1191;
    precise float temp_1192;
    precise float temp_1193;
    precise float temp_1194;
    precise float temp_1195;
    precise float temp_1196;
    precise float temp_1197;
    precise float temp_1198;
    bool temp_1199;
    precise float temp_1200;
    precise float temp_1201;
    precise float temp_1202;
    precise float temp_1203;
    precise float temp_1204;
    precise float temp_1205;
    precise float temp_1206;
    bool temp_1207;
    precise float temp_1208;
    precise float temp_1209;
    precise float temp_1210;
    precise float temp_1211;
    precise float temp_1212;
    precise float temp_1213;
    precise float temp_1214;
    int temp_1215;
    int temp_1216;
    precise float temp_1217;
    precise float temp_1218;
    precise float temp_1219;
    precise float temp_1220;
    precise float temp_1221;
    precise float temp_1222;
    precise float temp_1223;
    precise float temp_1224;
    precise float temp_1225;
    precise float temp_1226;
    precise float temp_1227;
    precise float temp_1228;
    precise float temp_1229;
    precise float temp_1230;
    precise vec3 temp_1231;
    precise float temp_1232;
    precise vec3 temp_1233;
    precise vec4 temp_1234;
    precise float temp_1235;
    precise float temp_1236;
    bool temp_1237;
    precise float temp_1238;
    precise float temp_1239;
    precise float temp_1240;
    precise float temp_1241;
    precise float temp_1242;
    precise float temp_1243;
    precise float temp_1244;
    precise float temp_1245;
    precise float temp_1246;
    precise float temp_1247;
    precise float temp_1248;
    precise float temp_1249;
    precise float temp_1250;
    precise float temp_1251;
    precise float temp_1252;
    precise float temp_1253;
    precise float temp_1254;
    precise float temp_1255;
    precise float temp_1256;
    temp_1146 = false;
    temp_1050 = false;
    temp_1049 = false;
    temp_767 = false;
    temp_653 = false;
    temp_638 = false;
    temp_659 = false;
    temp_658 = false;
    temp_565 = false;
    temp_564 = false;
    temp_9 = in_attr3.x;
    temp_10 = in_attr3.z;
    temp_11 = gl_FragCoord.x * fp_c3.data[18].z;
    temp_12 = gl_FragCoord.y * fp_c3.data[18].w;
    temp_13 = texture(fp_t_tcb_8, vec2(in_attr6.x, in_attr6.y)).xy;
    temp_14 = temp_9 + fp_c4.data[4].x;
    temp_15 = texture(fp_t_tcb_8, vec2(in_attr7.x, in_attr7.y)).xy;
    temp_16 = temp_10 + fp_c4.data[4].z;
    temp_17 = texture(fp_t_tcb_10, vec2(fma(temp_14, fp_c6.data[41].z, (-(fp_c6.data[41].x))), fma(temp_16, fp_c6.data[41].w, (-(fp_c6.data[41].y))))).yz;
    temp_18 = texture(fp_t_tcb_E, vec2(temp_11, temp_12)).xyzw;
    temp_19 = temp_18.x;
    temp_20 = temp_18.w;
    temp_21 = in_attr3.y;
    temp_22 = fma(fp_c4.data[4].z, fp_c3.data[1].z, fma(fp_c4.data[4].x, fp_c3.data[1].x, fp_c4.data[4].y * fp_c3.data[1].y)) + fp_c3.data[1].w + fma(temp_10, fp_c3.data[1].z, fma(temp_9, fp_c3.data[1].x, temp_21 * fp_c3.data[1].y));
    temp_23 = fma(fp_c4.data[4].z, fp_c3.data[0].z, fma(fp_c4.data[4].x, fp_c3.data[0].x, fp_c4.data[4].y * fp_c3.data[0].y)) + fp_c3.data[0].w + fma(temp_10, fp_c3.data[0].z, fma(temp_9, fp_c3.data[0].x, temp_21 * fp_c3.data[0].y));
    temp_24 = fma(fp_c4.data[4].z, fp_c3.data[2].z, fma(fp_c4.data[4].x, fp_c3.data[2].x, fp_c4.data[4].y * fp_c3.data[2].y)) + fp_c3.data[2].w + fma(temp_10, fp_c3.data[2].z, fma(temp_9, fp_c3.data[2].x, temp_21 * fp_c3.data[2].y));
    temp_25 = fma(temp_24, temp_24, fma(temp_23, temp_23, temp_22 * temp_22));
    temp_26 = temp_22 * inversesqrt(temp_25);
    temp_27 = temp_23 * inversesqrt(temp_25);
    temp_28 = temp_24 * inversesqrt(temp_25);
    temp_29 = clamp(fma(sqrt(temp_25), 0.00999999978, -0.5), 0.0, 1.0);
    temp_30 = clamp(fma(clamp(fma(in_attr2.z, temp_28, fma(in_attr2.x, temp_27, in_attr2.y * temp_26)) + 1.0, 0.0, 1.0), 2.50000024, -1.50000024), 0.0, 1.0);
    temp_31 = fma(clamp(sqrt(temp_25) * 0.25, 0.0, 1.0), -0.850000024, 0.850000024);
    temp_32 = fma((-(temp_30)), temp_30, 1.0);
    temp_33 = fma(min(temp_32, fma((-(temp_29)), temp_29, 1.0)), 0.899999976, 0.100000001);
    temp_34 = fma((-(temp_31)), temp_31, 1.0) * fp_c5.data[18].x * (-(1.0 / (temp_24 * fp_c3.data[17].y)));
    temp_35 = temp_33 * min(max(fma(temp_32, fma(temp_13.x, 2.0, -1.0), fma(temp_15.x, 2.0, -1.0)), -1.0), 1.0);
    temp_36 = temp_33 * min(max(fma(temp_32, fma(temp_13.y, 2.0, -1.0), fma(temp_15.y, 2.0, -1.0)), -1.0), 1.0);
    temp_37 = temp_35 * temp_34;
    temp_38 = temp_36 * temp_34;
    temp_39 = textureGather(fp_t_tcb_2E, vec2(temp_11 + temp_37, temp_12 + temp_38), 0).xyzw;
    temp_40 = temp_21 + fp_c4.data[4].y;
    temp_41 = in_attr5.z;
    temp_42 = in_attr5.y;
    temp_43 = clamp(((-(temp_40 + -0.200000003)) + fp_c3.data[12].w) * 2.5, 0.0, 1.0);
    temp_44 = fma(temp_35, 1.00393701, -0.003937006);
    temp_45 = fma(temp_36, 1.00393701, -0.003937006);
    temp_46 = fma(fma(temp_43, -2.0, 3.0) * (temp_43 * temp_43), 0.399999976, 0.600000024);
    temp_47 = temp_17.y * temp_46;
    temp_48 = temp_17.x * temp_46;
    temp_49 = in_attr5.x;
    temp_50 = sqrt(clamp((-(fma(temp_48, temp_48, temp_47 * temp_47))) + 1.0, 0.0, 1.0));
    temp_51 = fma(temp_47, fp_c3.data[0].z, fma(temp_48, fp_c3.data[0].x, temp_50 * fp_c3.data[0].y));
    temp_52 = fma(temp_47, fp_c3.data[2].z, fma(temp_48, fp_c3.data[2].x, temp_50 * fp_c3.data[2].y));
    temp_53 = fma(temp_47, fp_c3.data[1].z, fma(temp_48, fp_c3.data[1].x, temp_50 * fp_c3.data[1].y));
    temp_54 = in_attr4.x * temp_45;
    temp_55 = sqrt(clamp((-(fma(temp_44, temp_44, temp_45 * temp_45))) + 1.0, 0.0, 1.0));
    temp_56 = fma(temp_53, temp_55, fma(temp_42, temp_44, temp_54 * fma(temp_49, temp_52, (-(temp_41 * temp_51)))));
    temp_57 = fma(temp_51, temp_55, fma(temp_49, temp_44, temp_54 * fma(temp_41, temp_53, (-(temp_42 * temp_52)))));
    temp_58 = fma(temp_52, temp_55, fma(temp_41, temp_44, temp_54 * fma(temp_42, temp_51, (-(temp_49 * temp_53)))));
    temp_59 = inversesqrt(fma(temp_58, temp_58, fma(temp_57, temp_57, temp_56 * temp_56)));
    temp_60 = temp_56 * temp_59;
    temp_61 = temp_57 * temp_59;
    temp_62 = temp_58 * temp_59;
    temp_63 = temp_26 * temp_60;
    temp_64 = fma(temp_28, temp_62, fma(temp_27, temp_61, temp_63));
    temp_65 = temp_64 + temp_64;
    temp_66 = fma(temp_60, (-(temp_65)), temp_26);
    temp_67 = fma(temp_61, (-(temp_65)), temp_27);
    temp_68 = fma(temp_62, (-(temp_65)), temp_28);
    temp_69 = fma(temp_68, fp_c3.data[11].z, fma(temp_67, fp_c3.data[11].x, temp_66 * fp_c3.data[11].y));
    temp_70 = max(temp_19, fp_c3.data[14].x);
    temp_71 = min((-(temp_24)), temp_18.y);
    temp_72 = (-(temp_40)) + (temp_18.z + fp_c3.data[12].w);
    temp_73 = temp_69 != 0.0;
    temp_74 = fma(temp_68, fp_c3.data[13].z, fma(temp_67, fp_c3.data[13].x, temp_66 * fp_c3.data[13].y));
    temp_75 = temp_71 > temp_70 ? temp_72 : 0.0;
    temp_76 = temp_75 > 0.0;
    temp_77 = floatBitsToInt(temp_70);
    temp_78 = floatBitsToInt(temp_72);
    temp_79 = (undef != 0);
    temp_80 = temp_71;
    temp_81 = temp_63;
    temp_82 = temp_20;
    temp_83 = 0.100000001;
    if (!temp_73)
    {
        temp_84 = !(temp_74 < 0.0);
        temp_85 = temp_84 ? 0 : 1;
        temp_77 = temp_85;
        temp_78 = ~temp_85 + 1 + 1;
        temp_79 = temp_84;
    }
    temp_86 = temp_77;
    temp_87 = temp_78;
    temp_88 = temp_79;
    temp_89 = temp_87;
    temp_90 = intBitsToFloat(temp_86);
    temp_91 = temp_88;
    if (!(temp_74 > 0.0 || temp_73))
    {
        temp_89 = ~temp_86 + 1;
    }
    temp_92 = temp_89;
    temp_93 = intBitsToFloat(temp_92);
    if (!temp_76)
    {
        temp_90 = fp_c6.data[5].x;
    }
    temp_94 = temp_90;
    temp_95 = temp_94;
    if (!temp_73)
    {
        temp_80 = float(temp_92);
    }
    temp_96 = temp_80;
    if (!temp_76)
    {
        temp_81 = fp_c6.data[5].y;
        temp_93 = fp_c6.data[5].z;
    }
    temp_97 = temp_81;
    temp_98 = temp_93;
    temp_99 = temp_97;
    temp_100 = temp_98;
    if (!(!temp_76))
    {
        temp_101 = int(trunc(min(max(0.0, temp_20), 4.5999999)));
        temp_102 = temp_101 << 5;
        temp_103 = temp_75 * (1.0 / (-(fp_c6.data[23].y))) * fp_c6.data[(int(uint(temp_102) >> 4)) + 46].x;
        temp_82 = intBitsToFloat(temp_101);
        temp_95 = exp2(temp_103 * (-(fp_c6.data[(int(uint(temp_102) >> 4)) + 45].x))) * fp_c6.data[5].x;
        temp_99 = exp2(temp_103 * (-(fp_c6.data[(int(uint(temp_102) >> 4)) + 45].y))) * fp_c6.data[5].y;
        temp_100 = exp2(temp_103 * (-(fp_c6.data[(int(uint(temp_102) >> 4)) + 45].z))) * fp_c6.data[5].z;
    }
    temp_104 = temp_82;
    temp_105 = temp_95;
    temp_106 = temp_99;
    temp_107 = temp_100;
    temp_108 = temp_104;
    if (!temp_73)
    {
        temp_108 = temp_96 * 1.57079637;
    }
    temp_109 = temp_108;
    temp_110 = temp_109;
    if (!(!temp_73))
    {
        temp_111 = min(abs(temp_69), abs(temp_74)) * (1.0 / max(abs(temp_69), abs(temp_74)));
        temp_112 = temp_111 * temp_111;
        temp_113 = fma(temp_111, temp_112 * fma(temp_112, fma(temp_112, -0.0464964733, 0.159314215), -0.327622771), temp_111);
        temp_114 = temp_113;
        if (abs(temp_74) > abs(temp_69))
        {
            temp_114 = (-(temp_113)) + 1.57079637;
        }
        temp_115 = temp_114;
        temp_116 = temp_115;
        if (!(!(temp_69 < 0.0)))
        {
            temp_116 = (-(temp_115)) + 3.14159274;
        }
        temp_117 = temp_116;
        temp_110 = !(!(temp_74 < 0.0)) ? (-(temp_117)) : temp_117;
    }
    temp_118 = temp_110;
    temp_119 = fma(temp_118, 0.159154937, 1.0);
    temp_120 = temp_119 + (-(floor(temp_119)));
    temp_121 = fma(temp_52, temp_62, fma(temp_51, temp_61, temp_53 * temp_60));
    temp_122 = clamp((temp_24 + fma(min(min(temp_39.x, temp_39.y), min(temp_39.z, temp_39.w)), fp_c3.data[16].x, fp_c3.data[14].x)) * fp_c5.data[18].y, 0.0, 1.0);
    temp_124 = Shuffle(floatBitsToInt(temp_120), 0, 0x1C03, temp_123);
    temp_125 = fma(temp_118, 0.159154937, 0.5);
    temp_127 = Shuffle(floatBitsToInt(temp_125), 0, 0x1C03, temp_126);
    temp_128 = fma((-(temp_60)), temp_121, temp_53) * 0.300000012;
    temp_129 = fma((-(temp_61)), temp_121, temp_51) * 0.300000012;
    temp_130 = fma(fma(temp_37, temp_122, temp_11), 0.5, 0.5);
    temp_131 = Helper_SwizzleAdd(intBitsToFloat(temp_124), temp_120, 235);
    temp_132 = fma((-(temp_62)), temp_121, temp_52) * 0.300000012;
    temp_133 = Helper_SwizzleAdd(intBitsToFloat(temp_127), temp_125, 235);
    temp_135 = Shuffle(floatBitsToInt(temp_131), 1, 0x1C03, temp_134);
    temp_137 = Shuffle(floatBitsToInt(temp_133), 1, 0x1C03, temp_136);
    temp_138 = temp_40 + fma(temp_132, fp_c3.data[12].z, fma(temp_129, fp_c3.data[12].x, temp_128 * fp_c3.data[12].y));
    temp_139 = temp_14 + fma(temp_132, fp_c3.data[11].z, fma(temp_129, fp_c3.data[11].x, temp_128 * fp_c3.data[11].y));
    temp_141 = Shuffle(floatBitsToInt(temp_133), 2, 0x1C03, temp_140);
    temp_142 = temp_16 + fma(temp_132, fp_c3.data[13].z, fma(temp_129, fp_c3.data[13].x, temp_128 * fp_c3.data[13].y));
    temp_143 = fma(fma(temp_38, temp_122, temp_12), 0.5, 0.5);
    temp_145 = Shuffle(floatBitsToInt(temp_131), 2, 0x1C03, temp_144);
    temp_146 = fma(temp_68, fp_c3.data[12].z, fma(temp_67, fp_c3.data[12].x, temp_66 * fp_c3.data[12].y));
    temp_147 = 1.0 / (fma(temp_142, fp_c3.data[0x31A].z, fma(temp_139, fp_c3.data[0x31A].x, temp_138 * fp_c3.data[0x31A].y)) + fp_c3.data[0x31A].w);
    temp_148 = textureGather(fp_t_tcb_2E, vec2(fma(0.25, fp_c3.data[18].z, temp_11), fma(0.25, fp_c3.data[18].w, temp_12)), 0).xzw;
    temp_149 = texture(fp_t_tcb_A, vec2(!(!(abs(intBitsToFloat(temp_137)) + abs(intBitsToFloat(temp_141)) + -9.99999975E-05 < abs(intBitsToFloat(temp_135)) + abs(intBitsToFloat(temp_145)))) ? temp_125 : 0.0, fma(temp_146, 0.5, 0.5))).x;
    temp_150 = texture(fp_t_tcb_2A, vec2((fma(temp_142, fp_c3.data[0x317].z, fma(temp_139, fp_c3.data[0x317].x, temp_138 * fp_c3.data[0x317].y)) + fp_c3.data[0x317].w) * temp_147, (fma(temp_142, fp_c3.data[0x318].z, fma(temp_139, fp_c3.data[0x318].x, temp_138 * fp_c3.data[0x318].y)) + fp_c3.data[0x318].w) * temp_147)).x;
    temp_151 = texture(fp_t_tcb_2C, vec2(abs(temp_130 + (-(floor(temp_130))) + -0.5) * 2.0, abs(temp_143 + (-(floor(temp_143))) + -0.5) * 2.0)).xyz;
    temp_152 = temp_151.y;
    temp_153 = fma(fp_c3.data[7].z, 0.5, temp_11 + -0.5);
    temp_154 = fma(fp_c3.data[8].z, -0.5, temp_12 + -0.5);
    temp_155 = clamp(temp_64 + 1.0, 0.0, 1.0);
    temp_156 = fp_c3.data[17].x * -2.0;
    temp_157 = fp_c3.data[17].y * 2.0;
    temp_158 = temp_156 * temp_153;
    temp_159 = temp_157 * temp_154;
    temp_160 = clamp(fma(temp_155, 2.50000024, -1.50000024), 0.0, 1.0);
    temp_161 = in_attr12.x;
    temp_162 = temp_22 + temp_128;
    temp_163 = temp_23 + temp_129;
    temp_164 = temp_24 + temp_132;
    temp_165 = fma(temp_148.z, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_166 = fma(temp_148.y, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_167 = fma(temp_148.x, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_168 = temp_158 * (-(temp_165));
    temp_169 = temp_159 * (-(temp_165));
    temp_170 = temp_165 + (-(temp_166));
    temp_171 = temp_165 + (-(temp_167));
    temp_172 = fma(temp_158, (-(temp_167)), (-(temp_168)));
    temp_173 = fma(temp_156 * (temp_153 + fp_c3.data[18].z), (-(temp_166)), (-(temp_168)));
    temp_174 = fma(temp_159, (-(temp_166)), (-(temp_169)));
    temp_175 = fma(temp_157 * (temp_154 + fp_c3.data[18].w), (-(temp_167)), (-(temp_169)));
    temp_176 = fma(temp_173, temp_171, (-(temp_170 * temp_172)));
    temp_177 = fma(temp_170, temp_175, (-(temp_174 * temp_171)));
    temp_178 = fma(temp_174, temp_172, (-(temp_173 * temp_175)));
    temp_179 = inversesqrt(fma(temp_178, temp_178, fma(temp_177, temp_177, temp_176 * temp_176)));
    temp_180 = temp_176 * temp_179;
    temp_181 = temp_177 * temp_179;
    temp_182 = temp_178 * temp_179;
    temp_183 = fma(temp_62, fp_c3.data[11].z, fma(temp_61, fp_c3.data[11].x, temp_60 * fp_c3.data[11].y));
    temp_184 = fma(temp_62, fp_c3.data[12].z, fma(temp_61, fp_c3.data[12].x, temp_60 * fp_c3.data[12].y));
    temp_185 = fma(temp_182, fp_c3.data[11].z, fma(temp_181, fp_c3.data[11].x, temp_180 * fp_c3.data[11].y)) + (-(temp_183));
    temp_186 = fma(temp_62, fp_c3.data[13].z, fma(temp_61, fp_c3.data[13].x, temp_60 * fp_c3.data[13].y));
    temp_187 = fma(temp_182, fp_c3.data[12].z, fma(temp_181, fp_c3.data[12].x, temp_180 * fp_c3.data[12].y)) + (-(temp_184));
    temp_188 = temp_155 * temp_155;
    temp_189 = fma(temp_182, fp_c3.data[13].z, fma(temp_181, fp_c3.data[13].x, temp_180 * fp_c3.data[13].y)) + (-(temp_186));
    temp_190 = fma(temp_185, fp_c6.data[67].w, temp_183);
    temp_191 = fma(temp_187, fp_c6.data[67].w, temp_184);
    temp_192 = fma(temp_189, fp_c6.data[67].w, temp_186);
    temp_193 = temp_151.x * fp_c5.data[8].x;
    temp_194 = temp_161 * fma(clamp(fma(temp_146, 50.0, 0.5), 0.0, 1.0), 0.949999988, 0.0500000007);
    temp_195 = temp_194 * fp_c5.data[19].w;
    temp_196 = fma((-(temp_24)), fp_c6.data[66].z, 1.0) * fma(exp2(log2(abs(clamp(fma((-(fma(temp_189, fp_c6.data[112].w, temp_186))), fp_c6.data[23].z, fma((-(fma(temp_187, fp_c6.data[112].w, temp_184))), fp_c6.data[23].y, (-(fma(temp_185, fp_c6.data[112].w, temp_183) * fp_c6.data[23].x)))), 0.0, 1.0))) * fp_c6.data[112].z), (-(fp_c6.data[112].x)) + fp_c6.data[112].y, fp_c6.data[112].x);
    temp_197 = fma(temp_194 * fma(temp_188 * (temp_155 * temp_188), 0.980000019, 0.0199999996), fp_c5.data[18].z + -1.0, 1.0);
    temp_198 = fma(fma(temp_180 + (-(temp_60)), fp_c6.data[112].w, temp_60), temp_196, temp_22);
    temp_199 = fma(fma(temp_181 + (-(temp_61)), fp_c6.data[112].w, temp_61), temp_196, temp_23);
    temp_200 = fma(fma(temp_182 + (-(temp_62)), fp_c6.data[112].w, temp_62), temp_196, temp_24);
    temp_201 = fma(exp2(log2(abs(clamp(fma((-(temp_192)), fp_c6.data[23].z, fma((-(temp_191)), fp_c6.data[23].y, (-(temp_190 * fp_c6.data[23].x)))), 0.0, 1.0))) * fp_c6.data[67].z), (-(fp_c6.data[67].x)) + fp_c6.data[67].y, fp_c6.data[67].x);
    temp_202 = fma(temp_190, temp_201, temp_14);
    temp_203 = fma(temp_191, temp_201, temp_40);
    temp_204 = fma(temp_192, temp_201, temp_16);
    temp_205 = max(0.0, clamp(fma(temp_142, fp_c3.data[0x319].z, fma(temp_139, fp_c3.data[0x319].x, temp_138 * fp_c3.data[0x319].y)) + fp_c3.data[0x319].w, 0.0, 1.0) > temp_150 ? 1.0 : 0.0);
    temp_206 = fma(temp_199, fp_c3.data[0x309].x, temp_198 * fp_c3.data[0x309].y);
    temp_207 = fma(temp_199, fp_c3.data[0x30A].x, temp_198 * fp_c3.data[0x30A].y);
    temp_208 = fma(temp_199, fp_c3.data[0x30E].x, temp_198 * fp_c3.data[0x30E].y);
    temp_209 = temp_205 < 1.0 && 0.0 != fp_c6.data[64].z;
    temp_210 = fma(temp_200, fp_c3.data[0x305].z, fma(temp_199, fp_c3.data[0x305].x, temp_198 * fp_c3.data[0x305].y));
    temp_211 = fma(temp_200, fp_c3.data[0x306].z, fma(temp_199, fp_c3.data[0x306].x, temp_198 * fp_c3.data[0x306].y));
    temp_212 = fma(temp_200, fp_c3.data[0x308].z, fma(temp_199, fp_c3.data[0x308].x, temp_198 * fp_c3.data[0x308].y));
    temp_213 = fma(temp_200, fp_c3.data[0x304].z, fma(temp_199, fp_c3.data[0x304].x, temp_198 * fp_c3.data[0x304].y));
    temp_214 = fma(temp_200, fp_c3.data[0x309].z, temp_206);
    temp_215 = fma(temp_200, fp_c3.data[0x30B].z, fma(temp_199, fp_c3.data[0x30B].x, temp_198 * fp_c3.data[0x30B].y));
    temp_216 = fma(temp_200, fp_c3.data[0x30C].z, fma(temp_199, fp_c3.data[0x30C].x, temp_198 * fp_c3.data[0x30C].y));
    temp_217 = fma(temp_200, fp_c3.data[0x30E].z, temp_208);
    temp_218 = fma(temp_200, fp_c3.data[0x30F].z, fma(temp_199, fp_c3.data[0x30F].x, temp_198 * fp_c3.data[0x30F].y));
    temp_219 = temp_161 * (temp_149 * temp_149) * fma((-(temp_160)), temp_160, 1.0) * fp_c5.data[12].x;
    temp_220 = fma(temp_28, fp_c3.data[13].z, fma(temp_27, fp_c3.data[13].x, temp_26 * fp_c3.data[13].y));
    temp_221 = fma(temp_28, fp_c3.data[11].z, fma(temp_27, fp_c3.data[11].x, temp_26 * fp_c3.data[11].y));
    temp_222 = fma(temp_28, fp_c3.data[12].z, fma(temp_27, fp_c3.data[12].x, temp_26 * fp_c3.data[12].y));
    temp_223 = fma(temp_32, -0.0500000007, 0.100000001);
    temp_224 = temp_193;
    temp_225 = temp_206;
    temp_226 = temp_217;
    temp_227 = floatBitsToInt(temp_216);
    temp_228 = floatBitsToInt(temp_214);
    temp_229 = floatBitsToInt(temp_212);
    temp_230 = floatBitsToInt(temp_211);
    temp_231 = floatBitsToInt(temp_213);
    temp_232 = floatBitsToInt(temp_218);
    temp_233 = floatBitsToInt(temp_215);
    temp_234 = floatBitsToInt(temp_207);
    temp_235 = temp_152;
    temp_236 = floatBitsToInt(temp_210);
    temp_237 = floatBitsToInt(temp_208);
    if (!temp_209)
    {
        temp_224 = 0.0;
    }
    temp_238 = temp_224;
    temp_239 = temp_238;
    if (!(!temp_209))
    {
        temp_240 = (-(temp_24)) > fp_c3.data[0x315].y;
        temp_241 = fma(temp_200, fp_c3.data[0x307].z, fma(temp_199, fp_c3.data[0x307].x, temp_198 * fp_c3.data[0x307].y)) + fp_c3.data[0x307].w;
        temp_242 = temp_215 + fp_c3.data[0x30B].w;
        temp_243 = temp_218 + fp_c3.data[0x30F].w;
        temp_244 = temp_213 + fp_c3.data[0x304].w;
        temp_245 = temp_210 + fp_c3.data[0x305].w;
        temp_246 = temp_211 + fp_c3.data[0x306].w;
        temp_247 = temp_212 + fp_c3.data[0x308].w;
        temp_248 = temp_214 + fp_c3.data[0x309].w;
        temp_249 = 2;
        temp_250 = temp_241;
        temp_251 = temp_244;
        temp_252 = temp_245;
        temp_253 = temp_246;
        temp_254 = floatBitsToInt(temp_246);
        temp_255 = floatBitsToInt(temp_244);
        temp_256 = floatBitsToInt(temp_245);
        temp_228 = floatBitsToInt(temp_248);
        temp_229 = floatBitsToInt(temp_247);
        temp_232 = floatBitsToInt(temp_243);
        temp_233 = floatBitsToInt(temp_242);
        if (!temp_240)
        {
            temp_249 = 1;
        }
        temp_257 = temp_249;
        temp_258 = fma(temp_200, fp_c3.data[0x30A].z, temp_207) + fp_c3.data[0x30A].w;
        temp_259 = temp_257;
        if (!((-(temp_24)) > fp_c3.data[0x315].x))
        {
            temp_259 = !temp_240 ? 0 : 1;
        }
        temp_260 = temp_259;
        temp_261 = temp_216 + fp_c3.data[0x30C].w;
        temp_262 = fma(temp_200, fp_c3.data[0x30D].z, fma(temp_199, fp_c3.data[0x30D].x, temp_198 * fp_c3.data[0x30D].y)) + fp_c3.data[0x30D].w;
        temp_263 = temp_217 + fp_c3.data[0x30E].w;
        temp_264 = temp_260 + 1;
        temp_265 = intBitsToFloat(temp_260);
        temp_227 = floatBitsToInt(temp_261);
        if (!((-(temp_24)) > fp_c3.data[0x315].z))
        {
            temp_264 = temp_260;
        }
        temp_266 = temp_264;
        temp_267 = min(temp_266, 2) << 4;
        temp_268 = temp_267 == 0;
        temp_269 = temp_267 == 16;
        temp_270 = temp_267 == 32;
        temp_271 = intBitsToFloat(temp_266);
        temp_272 = temp_270;
        if (temp_268)
        {
            temp_225 = temp_241;
        }
        temp_273 = temp_225;
        temp_274 = temp_273;
        if (temp_269)
        {
            temp_274 = temp_242;
        }
        temp_275 = temp_274;
        temp_276 = temp_275;
        if (temp_270)
        {
            temp_276 = temp_243;
        }
        temp_277 = temp_276;
        temp_278 = floatBitsToInt(temp_277);
        if (temp_268)
        {
            temp_265 = temp_244;
        }
        temp_279 = temp_265;
        temp_280 = 1.0 / temp_277;
        temp_281 = temp_279;
        if (temp_268)
        {
            temp_226 = temp_245;
            temp_83 = temp_246;
        }
        temp_282 = temp_226;
        temp_283 = temp_83;
        temp_284 = temp_282;
        temp_285 = temp_283;
        if (temp_269)
        {
            temp_281 = temp_247;
            temp_284 = temp_248;
            temp_285 = temp_258;
        }
        temp_286 = temp_281;
        temp_287 = temp_284;
        temp_288 = temp_285;
        temp_289 = temp_286;
        temp_290 = temp_287;
        temp_291 = temp_288;
        if (temp_270)
        {
            temp_289 = temp_261;
            temp_290 = temp_262;
            temp_291 = temp_263;
        }
        temp_292 = temp_289;
        temp_293 = temp_290;
        temp_294 = temp_291;
        temp_295 = temp_280 * temp_292;
        temp_296 = texture(fp_t_tcb_20, vec4(temp_295, temp_280 * temp_293, float(int(clamp(uint(max(roundEven(float(temp_266)), 0.0)), 0u, 0xFFFFu))), clamp(temp_280 * temp_294, 0.0, 1.0)));
        temp_297 = temp_266 != 0;
        temp_298 = temp_280;
        temp_299 = temp_295;
        temp_300 = temp_295;
        if (!temp_297)
        {
            temp_278 = -1;
            temp_298 = 0.0;
        }
        temp_301 = temp_278;
        temp_302 = temp_298;
        temp_303 = temp_301;
        temp_304 = temp_302;
        if (!(!temp_297))
        {
            temp_305 = temp_266 + -1;
            temp_306 = temp_305 << 2;
            temp_307 = temp_306 == 0;
            temp_308 = temp_306 == 4;
            temp_309 = temp_306 == 8;
            temp_310 = temp_306 == 12;
            temp_311 = intBitsToFloat(temp_306);
            temp_271 = intBitsToFloat(temp_305);
            temp_272 = temp_309;
            if (temp_307)
            {
                temp_299 = fp_c6.data[65].x;
            }
            temp_312 = temp_299;
            temp_313 = temp_312;
            if (temp_308)
            {
                temp_313 = fp_c6.data[65].y;
            }
            temp_314 = temp_313;
            temp_315 = temp_314;
            if (temp_309)
            {
                temp_315 = fp_c6.data[65].z;
            }
            temp_316 = temp_315;
            temp_317 = temp_316;
            if (temp_310)
            {
                temp_317 = fp_c6.data[65].w;
            }
            temp_318 = temp_317;
            temp_300 = temp_318;
            if (temp_307)
            {
                temp_311 = fp_c3.data[0x315].x;
            }
            temp_319 = temp_311;
            temp_320 = temp_319;
            if (temp_308)
            {
                temp_320 = fp_c3.data[0x315].y;
            }
            temp_321 = temp_320;
            temp_322 = temp_321;
            if (temp_309)
            {
                temp_322 = fp_c3.data[0x315].z;
            }
            temp_323 = temp_322;
            temp_324 = temp_323;
            if (temp_310)
            {
                temp_324 = fp_c3.data[0x315].w;
            }
            temp_325 = temp_324;
            temp_326 = (-(temp_24)) + (-(temp_325));
            temp_303 = !(!(temp_326 < temp_318)) ? temp_305 : -1;
            temp_304 = clamp(temp_326 * (1.0 / temp_318), 0.0, 1.0);
        }
        temp_327 = temp_303;
        temp_328 = temp_304;
        temp_329 = temp_271;
        temp_330 = temp_272;
        temp_331 = temp_300;
        temp_332 = temp_327 != -1;
        temp_333 = clamp(fma((-(temp_24)), fp_c6.data[66].x, (-(fp_c6.data[66].y))), 0.0, 1.0);
        temp_334 = temp_329;
        temp_335 = temp_330;
        temp_336 = temp_331;
        temp_234 = floatBitsToInt(temp_333);
        if (!temp_332)
        {
            temp_334 = temp_296;
        }
        temp_337 = temp_334;
        temp_338 = temp_337;
        if (!(!temp_332))
        {
            temp_339 = min(temp_327, 2) << 4;
            temp_340 = temp_339 == 16;
            temp_341 = temp_339 == 32;
            temp_335 = temp_341;
            if (temp_340)
            {
                temp_250 = temp_242;
            }
            temp_342 = temp_250;
            temp_343 = temp_342;
            if (temp_341)
            {
                temp_343 = temp_243;
            }
            temp_344 = temp_343;
            if (temp_340)
            {
                temp_251 = temp_247;
            }
            temp_345 = temp_251;
            temp_346 = temp_345;
            if (temp_341)
            {
                temp_346 = temp_261;
            }
            temp_347 = temp_346;
            temp_348 = 1.0 / temp_344;
            temp_255 = floatBitsToInt(temp_347);
            if (temp_340)
            {
                temp_252 = temp_248;
                temp_253 = temp_258;
            }
            temp_349 = temp_252;
            temp_350 = temp_253;
            temp_351 = temp_349;
            temp_352 = temp_350;
            if (temp_341)
            {
                temp_351 = temp_262;
                temp_352 = temp_263;
            }
            temp_353 = temp_351;
            temp_354 = temp_352;
            temp_355 = texture(fp_t_tcb_20, vec4(temp_348 * temp_347, temp_348 * temp_353, float(int(clamp(uint(max(roundEven(float(temp_327)), 0.0)), 0u, 0xFFFFu))), clamp(temp_348 * temp_354, 0.0, 1.0)));
            temp_338 = fma((-(temp_296)) + temp_355, temp_328, temp_296);
            temp_254 = floatBitsToInt(temp_354);
            temp_336 = temp_355;
            temp_256 = floatBitsToInt(temp_353);
        }
        temp_356 = temp_338;
        temp_357 = temp_254;
        temp_358 = temp_255;
        temp_359 = temp_335;
        temp_360 = temp_336;
        temp_361 = temp_256;
        temp_239 = max(0.0, (-(fma(temp_333, (-(temp_356)) + 1.0, temp_356))) + 1.0);
        temp_230 = temp_357;
        temp_231 = temp_358;
        temp_91 = temp_359;
        temp_235 = temp_360;
        temp_236 = temp_361;
    }
    temp_362 = temp_239;
    temp_363 = temp_227;
    temp_364 = temp_228;
    temp_365 = temp_229;
    temp_366 = temp_230;
    temp_367 = temp_231;
    temp_368 = temp_232;
    temp_369 = temp_233;
    temp_370 = temp_91;
    temp_371 = temp_234;
    temp_372 = temp_235;
    temp_373 = temp_236;
    temp_374 = 0.0 != fp_c6.data[64].w;
    temp_375 = temp_372;
    temp_376 = temp_363;
    temp_377 = temp_364;
    temp_378 = temp_365;
    temp_379 = temp_366;
    temp_380 = temp_367;
    temp_381 = temp_368;
    temp_382 = temp_369;
    temp_383 = temp_370;
    temp_384 = temp_371;
    temp_385 = temp_373;
    temp_386 = temp_362;
    temp_387 = temp_367;
    temp_388 = temp_368;
    temp_389 = temp_369;
    temp_390 = temp_373;
    temp_391 = temp_362;
    temp_392 = temp_367;
    temp_393 = temp_368;
    temp_394 = temp_369;
    temp_395 = temp_373;
    if (!temp_374)
    {
        temp_375 = 1.0;
    }
    temp_396 = temp_375;
    temp_397 = temp_396;
    if (!(!temp_374))
    {
        temp_398 = (min(max(0, int(trunc(log2(max(temp_24 * fp_c3.data[151].x, 1.0)) * 0.693147182 * fp_c3.data[150].w))), -2 + floatBitsToInt(fp_c3.data[149].z) + 1) * floatBitsToInt(fp_c3.data[148].y) + min(max(0, int(trunc(temp_12 * float(floatBitsToInt(fp_c3.data[148].x))))), -2 + floatBitsToInt(fp_c3.data[148].x) + 1) * floatBitsToInt(fp_c3.data[149].y) + min(max(0, int(trunc(temp_11 * float(floatBitsToInt(fp_c3.data[149].y))))), -2 + floatBitsToInt(fp_c3.data[149].y) + 1)) * floatBitsToInt(fp_c3.data[148].w) + floatBitsToInt(fp_c3.data[148].z) << 2;
        temp_398 = floatBitsToInt(readInvocationARB(intBitsToFloat(temp_398), gl_SubGroupInvocationARB & 0xFFFFFFFCu));
        temp_399 = uintBitsToFloat(fp_s0.data[int(uint(temp_398 + 8) >> 2)]);
        temp_400 = floatBitsToInt(temp_399) > 0;
        temp_401 = intBitsToFloat(temp_398);
        if (!temp_400)
        {
            temp_401 = 1.0;
        }
        temp_402 = temp_401;
        temp_403 = temp_402;
        if (!(!temp_400))
        {
            temp_404 = 0;
            temp_405 = undef;
            temp_406 = undef;
            temp_407 = undef;
            temp_408 = 0.0;
            temp_409 = undef;
            temp_410 = temp_362;
            temp_411 = 0;
            temp_412 = 1.0;
            do
            {
                temp_413 = temp_404;
                temp_414 = temp_376;
                temp_415 = temp_377;
                temp_416 = temp_378;
                temp_417 = temp_379;
                temp_418 = temp_380;
                temp_419 = temp_381;
                temp_420 = temp_382;
                temp_421 = temp_383;
                temp_422 = temp_384;
                temp_423 = temp_237;
                temp_424 = temp_405;
                temp_425 = temp_406;
                temp_426 = temp_407;
                temp_427 = temp_408;
                temp_428 = temp_409;
                temp_429 = floatBitsToInt(temp_410);
                temp_430 = temp_411;
                temp_431 = temp_412;
                temp_432 = temp_385;
                temp_433 = uintBitsToFloat(fp_s0.data[int(uint(int(fp_s0.data[int(uint(temp_398 + 12) >> 2)]) + floatBitsToInt(fp_c3.data[149].x) + temp_413 << 2) >> 2)]);
                temp_434 = floatBitsToInt(temp_433) * 96;
                temp_435 = temp_434 + 96;
                temp_436 = uintBitsToFloat(fp_s1.data[int(uint(temp_435) >> 2)]);
                temp_437 = uintBitsToFloat(fp_s1.data[int(uint(temp_435 + 8) >> 2)]);
                temp_438 = uintBitsToFloat(fp_s1.data[int(uint(temp_435 + 12) >> 2)]);
                temp_439 = temp_413 + 1;
                temp_440 = temp_434 + 80;
                temp_404 = temp_439;
                temp_441 = temp_421;
                temp_442 = temp_424;
                temp_443 = temp_425;
                temp_444 = temp_426;
                temp_445 = temp_427;
                temp_446 = temp_428;
                temp_447 = temp_422;
                temp_448 = temp_423;
                temp_449 = temp_424;
                temp_450 = temp_425;
                temp_451 = temp_426;
                temp_452 = temp_427;
                temp_453 = temp_428;
                temp_454 = temp_427;
                temp_455 = temp_430;
                temp_456 = intBitsToFloat(temp_429);
                temp_457 = temp_431;
                temp_458 = temp_414;
                temp_459 = temp_415;
                temp_460 = temp_416;
                temp_461 = temp_417;
                temp_462 = temp_418;
                temp_463 = temp_419;
                temp_464 = temp_420;
                temp_465 = temp_421;
                temp_466 = temp_422;
                temp_467 = temp_423;
                temp_468 = temp_424;
                temp_469 = temp_425;
                temp_470 = temp_426;
                temp_471 = temp_427;
                temp_472 = temp_428;
                temp_473 = temp_429;
                temp_474 = intBitsToFloat(temp_430);
                temp_475 = temp_431;
                temp_476 = temp_432;
                if (!(int(fp_s1.data[int(uint(temp_434 + 16) >> 2)]) != 202 || !((floatBitsToInt(temp_436) | int(fp_s1.data[int(uint(temp_435 + 4) >> 2)])) != 0)))
                {
                    temp_477 = floatBitsToInt(temp_433) * 96 + 32;
                    temp_478 = temp_477 + 32;
                    temp_479 = uintBitsToFloat(fp_s1.data[int(uint(temp_478 + 12) >> 2)]);
                    temp_480 = temp_477 + 16;
                    temp_481 = uintBitsToFloat(fp_s1.data[int(uint(temp_477 + 4) >> 2)]);
                    temp_482 = uintBitsToFloat(fp_s1.data[int(uint(temp_477 + 8) >> 2)]);
                    temp_483 = uintBitsToFloat(fp_s1.data[int(uint(temp_477 + 12) >> 2)]);
                    temp_484 = uintBitsToFloat(fp_s1.data[int(uint(temp_480) >> 2)]);
                    temp_485 = temp_479 + fma(temp_204, uintBitsToFloat(fp_s1.data[int(uint(temp_478 + 8) >> 2)]), fma(temp_202, uintBitsToFloat(fp_s1.data[int(uint(temp_478) >> 2)]), temp_203 * uintBitsToFloat(fp_s1.data[int(uint(temp_478 + 4) >> 2)])));
                    temp_486 = fma(temp_202, temp_484, temp_203 * uintBitsToFloat(fp_s1.data[int(uint(temp_480 + 4) >> 2)]));
                    temp_487 = uintBitsToFloat(fp_s1.data[int(uint(temp_480 + 12) >> 2)]) + fma(temp_204, uintBitsToFloat(fp_s1.data[int(uint(temp_480 + 8) >> 2)]), temp_486);
                    temp_488 = temp_483 + fma(temp_204, temp_482, fma(temp_202, uintBitsToFloat(fp_s1.data[int(uint(temp_477) >> 2)]), temp_203 * temp_481));
                    temp_489 = floatBitsToInt(temp_481);
                    temp_490 = floatBitsToInt(temp_482);
                    temp_491 = floatBitsToInt(temp_483);
                    temp_492 = floatBitsToInt(temp_484);
                    temp_493 = floatBitsToInt(temp_488);
                    temp_494 = floatBitsToInt(temp_487);
                    temp_495 = floatBitsToInt(temp_486);
                    temp_496 = floatBitsToInt(temp_488);
                    temp_497 = floatBitsToInt(temp_487);
                    temp_458 = floatBitsToInt(temp_479);
                    temp_459 = floatBitsToInt(temp_481);
                    temp_460 = floatBitsToInt(temp_482);
                    temp_461 = floatBitsToInt(temp_483);
                    temp_462 = floatBitsToInt(temp_486);
                    temp_463 = floatBitsToInt(temp_488);
                    temp_464 = floatBitsToInt(temp_487);
                    temp_476 = floatBitsToInt(temp_484);
                    if (!(temp_485 >= 1.0))
                    {
                        temp_498 = uintBitsToFloat(fp_s1.data[int(uint(temp_440) >> 2)]);
                        temp_499 = uintBitsToFloat(fp_s1.data[int(uint(temp_440 + 4) >> 2)]);
                        temp_500 = uintBitsToFloat(fp_s1.data[int(uint(temp_440 + 8) >> 2)]);
                        temp_501 = uintBitsToFloat(fp_s1.data[int(uint(temp_440 + 12) >> 2)]);
                        temp_502 = float(bitfieldExtract(floatBitsToUint(temp_498) >> 2, 0, 2));
                        temp_503 = temp_502 != 1.0;
                        temp_504 = temp_503;
                        temp_505 = floatBitsToInt(temp_501);
                        if (!temp_503)
                        {
                            temp_441 = false;
                        }
                        temp_506 = temp_441;
                        temp_507 = temp_506;
                        if (!(!temp_503))
                        {
                            temp_508 = fma(abs(fma(temp_11, 2.0, -1.0) * fp_c3.data[15].z) * 0.714285731 * (abs(fma(temp_11, 2.0, -1.0) * fp_c3.data[15].z) * 0.714285731), -0.899999976, 0.899999976);
                            temp_509 = (temp_502 + -1.0) * ((-(abs(fma(temp_12, 2.0, -1.0) * fp_c6.data[40].y))) + temp_508);
                            temp_489 = floatBitsToInt(temp_509);
                            temp_490 = floatBitsToInt(temp_508);
                            temp_491 = 0x3F666666;
                            temp_507 = temp_509 < 0.0;
                            temp_492 = 0x3F800000;
                        }
                        temp_510 = temp_489;
                        temp_511 = temp_490;
                        temp_512 = temp_491;
                        temp_513 = temp_507;
                        temp_514 = temp_492;
                        temp_515 = temp_510;
                        temp_516 = temp_511;
                        temp_517 = temp_512;
                        temp_518 = temp_513;
                        temp_519 = temp_514;
                        if (temp_513)
                        {
                            temp_504 = false;
                        }
                        temp_520 = temp_504;
                        temp_521 = bitfieldExtract(floatBitsToUint(temp_437), 0, 4);
                        temp_522 = float(bitfieldExtract(floatBitsToUint(temp_437) >> 4, 0, 12));
                        temp_523 = bitfieldExtract(floatBitsToUint(temp_498), 0, 2);
                        temp_524 = float(bitfieldExtract(floatBitsToUint(temp_498) >> 4, 0, 12));
                        temp_525 = temp_520;
                        temp_526 = temp_520;
                        if (!temp_513)
                        {
                            temp_527 = float(bitfieldExtract(floatBitsToUint(temp_500), 8, 8));
                            temp_528 = int(temp_521) != 2;
                            temp_529 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_501)).y;
                            temp_530 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_499)).x;
                            temp_531 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_501)).x + fp_c3.data[12].w;
                            temp_532 = temp_529 + temp_531;
                            temp_533 = (-(temp_530)) + (-0.0 + unpackHalf2x16(floatBitsToUint(temp_499)).y);
                            temp_534 = sqrt(temp_25) + (-(temp_530));
                            temp_535 = float(bitfieldExtract(floatBitsToUint(temp_500), 16, 8));
                            temp_536 = ((-(temp_527)) + float(bitfieldExtract(floatBitsToUint(temp_500), 0, 8))) * 0.00392156886;
                            temp_537 = 1.0 / ((-(temp_532)) + ((-(temp_529)) + temp_531));
                            temp_538 = ((-(temp_535)) + float(bitfieldExtract(floatBitsToUint(temp_500), 24, 8))) * 0.00392156886;
                            temp_539 = clamp(fma(temp_527, -0.00392156886, (-(temp_485)) + 1.0) * (1.0 / temp_536), 0.0, 1.0) * 0.00392156886;
                            temp_540 = 1.0 / temp_538;
                            temp_541 = (-(clamp(temp_534 * (1.0 / temp_533), 0.0, 1.0))) + 1.0;
                            temp_542 = (-(clamp(fma(temp_535, -0.00392156886, (-(clamp((temp_40 + (-(temp_532))) * temp_537, 0.0, 1.0))) + 1.0) * temp_540, 0.0, 1.0))) + 1.0;
                            temp_543 = clamp(temp_542 * (temp_541 * (float(bitfieldExtract(floatBitsToUint(temp_498), 24, 8)) * temp_539)), 0.0, 1.0);
                            temp_544 = clamp(temp_541 * (float(bitfieldExtract(floatBitsToUint(temp_498), 16, 8)) * temp_539), 0.0, 1.0);
                            temp_545 = temp_543;
                            temp_546 = temp_536;
                            temp_547 = floatBitsToInt(temp_541);
                            temp_548 = floatBitsToInt(temp_542);
                            temp_549 = floatBitsToInt(temp_534);
                            temp_550 = floatBitsToInt(temp_537);
                            temp_551 = floatBitsToInt(temp_533);
                            temp_552 = floatBitsToInt(temp_538);
                            temp_553 = floatBitsToInt(temp_540);
                            temp_554 = temp_528;
                            temp_555 = temp_528;
                            temp_505 = floatBitsToInt(temp_541);
                            temp_515 = floatBitsToInt(temp_542);
                            temp_516 = floatBitsToInt(temp_534);
                            temp_517 = floatBitsToInt(temp_537);
                            temp_495 = floatBitsToInt(temp_533);
                            temp_518 = temp_528;
                            temp_447 = floatBitsToInt(temp_538);
                            temp_448 = floatBitsToInt(temp_544);
                            temp_519 = floatBitsToInt(temp_540);
                            if (!temp_528)
                            {
                                temp_545 = temp_543 * ((-(clamp(sqrt(fma(temp_16 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_438)).y + fp_c3.data[13].w)), temp_16 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_438)).y + fp_c3.data[13].w)), fma(temp_14 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_437)).y + fp_c3.data[11].w)), temp_14 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_437)).y + fp_c3.data[11].w)), (temp_40 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_438)).x + fp_c3.data[12].w))) * (temp_40 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_438)).x + fp_c3.data[12].w)))))) * 3.33333325, 0.0, 1.0))) + 1.0);
                            }
                            temp_556 = temp_545;
                            temp_557 = temp_544 != (-(temp_556));
                            if (!temp_557)
                            {
                                temp_525 = false;
                            }
                            temp_558 = temp_525;
                            temp_526 = temp_558;
                            if (!(!temp_557))
                            {
                                temp_559 = int(temp_523) != 0;
                                if (!temp_559)
                                {
                                    temp_560 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_488, temp_487, temp_485), 0.0);
                                    temp_561 = temp_560;
                                }
                                else
                                {
                                    temp_562 = uint(int(min(uint(int(temp_523) + -1), 3u)) << 2) >> 2;
                                    temp_563 = fp_c1.data[int(temp_562 >> 2)][int(temp_562) & 3];
                                    if (!(floatBitsToInt(temp_563) == 0x34F0))
                                    {
                                        temp_564 = floatBitsToInt(temp_563) == 0x3670;
                                        if (!temp_564)
                                        {
                                            temp_565 = true;
                                        }
                                    }
                                    if (!temp_564)
                                    {
                                        if (!temp_565)
                                        {
                                            temp_566 = fma(temp_524, 3.05250323E-05, temp_487);
                                            temp_567 = fma(temp_524, 3.05250323E-05, temp_488);
                                            temp_568 = fma(temp_524, -3.05250323E-05, temp_488);
                                            temp_569 = fma(temp_524, -3.05250323E-05, temp_487);
                                            temp_570 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_567, temp_566, temp_485), 0.0);
                                            temp_571 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_568, temp_566, temp_485), 0.0);
                                            temp_572 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_567, temp_569, temp_485), 0.0);
                                            temp_573 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_568, temp_569, temp_485), 0.0);
                                            temp_547 = floatBitsToInt(temp_572);
                                            temp_548 = floatBitsToInt(temp_573);
                                            temp_549 = floatBitsToInt(temp_436);
                                            temp_550 = floatBitsToInt(temp_485);
                                            temp_551 = floatBitsToInt(temp_485);
                                            temp_445 = temp_436;
                                            temp_561 = (temp_570 + temp_571 + temp_572 + temp_573) * 0.25;
                                            temp_553 = floatBitsToInt(temp_436);
                                        }
                                    }
                                    if (false || temp_565 || temp_564)
                                    {
                                        if (!temp_565 || temp_564)
                                        {
                                            temp_564 = false;
                                            temp_574 = fma(temp_524, 6.10500647E-05, temp_487);
                                            temp_575 = fma(temp_524, 6.10500647E-05, temp_488);
                                            temp_576 = fma(temp_524, -6.10500647E-05, temp_488);
                                            temp_577 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_488, temp_574, temp_485), 0.0);
                                            temp_578 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_575, temp_574, temp_485), 0.0);
                                            temp_579 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_576, temp_574, temp_485), 0.0);
                                            temp_580 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_575, temp_487, temp_485), 0.0);
                                            temp_581 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_488, temp_487, temp_485), 0.0);
                                            temp_582 = fma(temp_524, -6.10500647E-05, temp_487);
                                            temp_583 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_576, temp_487, temp_485), 0.0);
                                            temp_584 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_575, temp_582, temp_485), 0.0);
                                            temp_585 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_488, temp_582, temp_485), 0.0);
                                            temp_586 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_576, temp_582, temp_485), 0.0);
                                            temp_587 = temp_581 + (temp_578 + temp_577 + temp_579 + temp_580) + temp_583 + temp_584 + temp_585 + temp_586;
                                            temp_547 = floatBitsToInt(temp_582);
                                            temp_548 = floatBitsToInt(temp_487);
                                            temp_549 = floatBitsToInt(temp_436);
                                            temp_550 = floatBitsToInt(temp_485);
                                            temp_551 = floatBitsToInt(temp_485);
                                            temp_552 = floatBitsToInt(temp_485);
                                            temp_442 = floatBitsToInt(temp_578);
                                            temp_443 = floatBitsToInt(temp_587);
                                            temp_444 = floatBitsToInt(temp_580);
                                            temp_445 = temp_436;
                                            temp_561 = temp_587 * 0.111111112;
                                            temp_553 = floatBitsToInt(temp_436);
                                        }
                                        if (false || temp_565)
                                        {
                                            temp_565 = false;
                                            temp_588 = int(temp_523) != 3;
                                            if (temp_588)
                                            {
                                                temp_546 = 0.0;
                                            }
                                            temp_589 = temp_546;
                                            temp_561 = temp_589;
                                            if (!temp_588)
                                            {
                                                temp_590 = fma(temp_524, 9.15751007E-05, temp_487);
                                                temp_591 = fma(temp_524, 9.15751007E-05, temp_488);
                                                temp_592 = fma(temp_524, 3.05250323E-05, temp_488);
                                                temp_593 = fma(temp_524, -3.05250323E-05, temp_488);
                                                temp_594 = fma(temp_524, -9.15751007E-05, temp_488);
                                                temp_595 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_591, temp_590, temp_485), 0.0);
                                                temp_596 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_592, temp_590, temp_485), 0.0);
                                                temp_597 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_593, temp_590, temp_485), 0.0);
                                                temp_598 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_594, temp_590, temp_485), 0.0);
                                                temp_599 = fma(temp_524, 3.05250323E-05, temp_487);
                                                temp_600 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_591, temp_599, temp_485), 0.0);
                                                temp_601 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_592, temp_599, temp_485), 0.0);
                                                temp_602 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_593, temp_599, temp_485), 0.0);
                                                temp_603 = fma(temp_524, -3.05250323E-05, temp_487);
                                                temp_604 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_594, temp_599, temp_485), 0.0);
                                                temp_605 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_591, temp_603, temp_485), 0.0);
                                                temp_606 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_592, temp_603, temp_485), 0.0);
                                                temp_607 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_593, temp_603, temp_485), 0.0);
                                                temp_608 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_594, temp_603, temp_485), 0.0);
                                                temp_609 = fma(temp_524, -9.15751007E-05, temp_487);
                                                temp_610 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_591, temp_609, temp_485), 0.0);
                                                temp_611 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_592, temp_609, temp_485), 0.0);
                                                temp_612 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_593, temp_609, temp_485), 0.0);
                                                temp_613 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_594, temp_609, temp_485), 0.0);
                                                temp_614 = temp_607 + (temp_606 + (temp_602 + (temp_601 + (temp_595 + temp_596 + temp_597 + temp_598 + temp_600)) + temp_604 + temp_605)) + temp_608 + temp_610 + temp_611 + temp_612 + temp_613;
                                                temp_547 = floatBitsToInt(temp_611);
                                                temp_548 = floatBitsToInt(temp_612);
                                                temp_549 = floatBitsToInt(temp_591);
                                                temp_550 = floatBitsToInt(temp_610);
                                                temp_551 = floatBitsToInt(temp_485);
                                                temp_552 = floatBitsToInt(temp_485);
                                                temp_442 = floatBitsToInt(temp_614);
                                                temp_445 = temp_436;
                                                temp_561 = temp_614 * 0.0625;
                                                temp_553 = floatBitsToInt(temp_436);
                                            }
                                        }
                                    }
                                }
                                temp_615 = temp_547;
                                temp_616 = temp_548;
                                temp_617 = temp_549;
                                temp_618 = temp_550;
                                temp_619 = temp_551;
                                temp_620 = temp_552;
                                temp_621 = temp_442;
                                temp_622 = temp_443;
                                temp_623 = temp_444;
                                temp_624 = temp_445;
                                temp_625 = temp_561;
                                temp_626 = temp_553;
                                temp_627 = temp_624;
                                temp_628 = temp_615;
                                temp_629 = temp_616;
                                temp_630 = temp_617;
                                temp_631 = temp_618;
                                temp_632 = temp_619;
                                temp_633 = temp_620;
                                temp_634 = temp_621;
                                temp_635 = temp_622;
                                temp_636 = temp_623;
                                temp_637 = temp_626;
                                if (!(!(int(temp_521) >= 2)))
                                {
                                    temp_638 = temp_528;
                                    if (!temp_638)
                                    {
                                        temp_639 = fma(temp_522, 6.10500647E-05, temp_487);
                                        temp_640 = fma(temp_522, 6.10500647E-05, temp_488);
                                        temp_641 = fma(temp_522, -6.10500647E-05, temp_488);
                                        temp_642 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_640, temp_639, temp_485), 0.0);
                                        temp_643 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_488, temp_639, temp_485), 0.0);
                                        temp_644 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_641, temp_639, temp_485), 0.0);
                                        temp_645 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_640, temp_487, temp_485), 0.0);
                                        temp_646 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_488, temp_487, temp_485), 0.0);
                                        temp_647 = fma(temp_522, -6.10500647E-05, temp_487);
                                        temp_648 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_641, temp_487, temp_485), 0.0);
                                        temp_649 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_640, temp_647, temp_485), 0.0);
                                        temp_650 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_488, temp_647, temp_485), 0.0);
                                        temp_651 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_641, temp_647, temp_485), 0.0);
                                        temp_628 = floatBitsToInt(temp_651);
                                        temp_629 = floatBitsToInt(temp_485);
                                        temp_630 = floatBitsToInt(temp_436);
                                        temp_631 = floatBitsToInt(temp_650);
                                        temp_632 = floatBitsToInt(temp_647);
                                        temp_494 = floatBitsToInt(temp_647);
                                        temp_633 = floatBitsToInt(temp_485);
                                        temp_652 = (temp_646 + (temp_642 + temp_643 + temp_644 + temp_645) + temp_648 + temp_649 + temp_650 + temp_651) * 0.111111112;
                                        temp_637 = floatBitsToInt(temp_641);
                                        temp_653 = true;
                                    }
                                }
                                if (!temp_653 || temp_638)
                                {
                                    if (!temp_638)
                                    {
                                        temp_654 = int(temp_521) != 1;
                                        temp_554 = temp_654;
                                        temp_555 = temp_654;
                                    }
                                    if (!temp_654 && !temp_638)
                                    {
                                        if (!temp_559)
                                        {
                                            temp_655 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_488, temp_487, temp_485), 0.0);
                                            temp_652 = temp_655;
                                            temp_653 = true;
                                        }
                                        else
                                        {
                                            temp_656 = uint((int(min(uint(int(temp_523) + -1), 3u)) << 2) + 16) >> 2;
                                            temp_657 = fp_c1.data[int(temp_656 >> 2)][int(temp_656) & 3];
                                            if (!(floatBitsToInt(temp_657) == 0x41D0))
                                            {
                                                temp_658 = floatBitsToInt(temp_657) == 0x4350;
                                                if (!temp_658)
                                                {
                                                    temp_659 = true;
                                                }
                                            }
                                            if (!temp_658)
                                            {
                                                if (!temp_659)
                                                {
                                                    temp_660 = fma(temp_522, 3.05250323E-05, temp_487);
                                                    temp_661 = fma(temp_522, 3.05250323E-05, temp_488);
                                                    temp_662 = fma(temp_522, -3.05250323E-05, temp_487);
                                                    temp_663 = fma(temp_522, -3.05250323E-05, temp_488);
                                                    temp_664 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_661, temp_660, temp_485), 0.0);
                                                    temp_665 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_663, temp_660, temp_485), 0.0);
                                                    temp_666 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_661, temp_662, temp_485), 0.0);
                                                    temp_667 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_663, temp_662, temp_485), 0.0);
                                                    temp_628 = floatBitsToInt(temp_665);
                                                    temp_629 = floatBitsToInt(temp_666);
                                                    temp_630 = floatBitsToInt(temp_436);
                                                    temp_631 = floatBitsToInt(temp_667);
                                                    temp_632 = floatBitsToInt(temp_662);
                                                    temp_493 = floatBitsToInt(temp_663);
                                                    temp_494 = floatBitsToInt(temp_660);
                                                    temp_652 = (temp_664 + temp_665 + temp_666 + temp_667) * 0.25;
                                                    temp_637 = floatBitsToInt(temp_663);
                                                    temp_653 = true;
                                                }
                                            }
                                            if (!temp_653 || temp_659 || temp_658)
                                            {
                                                if (!temp_659 || temp_658)
                                                {
                                                    temp_658 = false;
                                                    temp_668 = fma(temp_522, 6.10500647E-05, temp_487);
                                                    temp_669 = fma(temp_522, 6.10500647E-05, temp_488);
                                                    temp_670 = fma(temp_522, -6.10500647E-05, temp_488);
                                                    temp_671 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_669, temp_668, temp_485), 0.0);
                                                    temp_672 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_488, temp_668, temp_485), 0.0);
                                                    temp_673 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_670, temp_668, temp_485), 0.0);
                                                    temp_674 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_669, temp_487, temp_485), 0.0);
                                                    temp_675 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_488, temp_487, temp_485), 0.0);
                                                    temp_676 = fma(temp_522, -6.10500647E-05, temp_487);
                                                    temp_677 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_670, temp_487, temp_485), 0.0);
                                                    temp_678 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_669, temp_676, temp_485), 0.0);
                                                    temp_679 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_488, temp_676, temp_485), 0.0);
                                                    temp_680 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_670, temp_676, temp_485), 0.0);
                                                    temp_628 = floatBitsToInt(temp_680);
                                                    temp_629 = floatBitsToInt(temp_485);
                                                    temp_630 = floatBitsToInt(temp_436);
                                                    temp_631 = floatBitsToInt(temp_679);
                                                    temp_632 = floatBitsToInt(temp_676);
                                                    temp_494 = floatBitsToInt(temp_676);
                                                    temp_633 = floatBitsToInt(temp_485);
                                                    temp_652 = (temp_675 + (temp_671 + temp_672 + temp_673 + temp_674) + temp_677 + temp_678 + temp_679 + temp_680) * 0.111111112;
                                                    temp_637 = floatBitsToInt(temp_670);
                                                    temp_653 = true;
                                                }
                                                if (!temp_653 || temp_659)
                                                {
                                                    temp_659 = false;
                                                    temp_681 = int(temp_523) != 3;
                                                    if (temp_681)
                                                    {
                                                        temp_627 = 0.0;
                                                    }
                                                    temp_682 = temp_627;
                                                    temp_652 = temp_682;
                                                    temp_653 = temp_681;
                                                    if (!temp_653)
                                                    {
                                                        temp_683 = fma(temp_522, 9.15751007E-05, temp_487);
                                                        temp_684 = fma(temp_522, 9.15751007E-05, temp_488);
                                                        temp_685 = fma(temp_522, 3.05250323E-05, temp_488);
                                                        temp_686 = fma(temp_522, -3.05250323E-05, temp_488);
                                                        temp_687 = fma(temp_522, -9.15751007E-05, temp_488);
                                                        temp_688 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_684, temp_683, temp_485), 0.0);
                                                        temp_689 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_685, temp_683, temp_485), 0.0);
                                                        temp_690 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_686, temp_683, temp_485), 0.0);
                                                        temp_691 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_687, temp_683, temp_485), 0.0);
                                                        temp_692 = fma(temp_522, 3.05250323E-05, temp_487);
                                                        temp_693 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_684, temp_692, temp_485), 0.0);
                                                        temp_694 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_685, temp_692, temp_485), 0.0);
                                                        temp_695 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_686, temp_692, temp_485), 0.0);
                                                        temp_696 = fma(temp_522, -3.05250323E-05, temp_487);
                                                        temp_697 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_687, temp_692, temp_485), 0.0);
                                                        temp_698 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_685, temp_696, temp_485), 0.0);
                                                        temp_699 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_684, temp_696, temp_485), 0.0);
                                                        temp_700 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_686, temp_696, temp_485), 0.0);
                                                        temp_701 = fma(temp_522, -9.15751007E-05, temp_487);
                                                        temp_702 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_687, temp_696, temp_485), 0.0);
                                                        temp_703 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_684, temp_701, temp_485), 0.0);
                                                        temp_704 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_685, temp_701, temp_485), 0.0);
                                                        temp_705 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_686, temp_701, temp_485), 0.0);
                                                        temp_706 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_436) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_436) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_687, temp_701, temp_485), 0.0);
                                                        temp_707 = temp_698 + (temp_695 + (temp_694 + (temp_688 + temp_689 + temp_690 + temp_691 + temp_693)) + temp_697 + temp_699);
                                                        temp_708 = temp_700 + temp_707 + temp_702;
                                                        temp_709 = temp_708 + temp_703;
                                                        temp_628 = floatBitsToInt(temp_701);
                                                        temp_629 = floatBitsToInt(temp_701);
                                                        temp_630 = floatBitsToInt(temp_709);
                                                        temp_631 = floatBitsToInt(temp_485);
                                                        temp_632 = floatBitsToInt(temp_485);
                                                        temp_493 = floatBitsToInt(temp_436);
                                                        temp_494 = floatBitsToInt(temp_485);
                                                        temp_633 = floatBitsToInt(temp_701);
                                                        temp_634 = floatBitsToInt(temp_697);
                                                        temp_635 = floatBitsToInt(temp_698);
                                                        temp_636 = floatBitsToInt(temp_707);
                                                        temp_446 = floatBitsToInt(temp_708);
                                                        temp_652 = (temp_709 + temp_704 + temp_705 + temp_706) * 0.0625;
                                                        temp_637 = floatBitsToInt(temp_436);
                                                        temp_653 = true;
                                                    }
                                                }
                                            }
                                        }
                                    }
                                    else
                                    {
                                        temp_638 = false;
                                        temp_710 = temp_554;
                                        temp_555 = temp_710;
                                        temp_652 = temp_625;
                                    }
                                }
                                temp_653 = false;
                                temp_711 = temp_628;
                                temp_712 = temp_629;
                                temp_713 = temp_630;
                                temp_714 = temp_631;
                                temp_715 = temp_632;
                                temp_716 = temp_493;
                                temp_717 = temp_494;
                                temp_718 = temp_555;
                                temp_719 = temp_633;
                                temp_720 = temp_634;
                                temp_721 = temp_635;
                                temp_722 = temp_636;
                                temp_723 = temp_446;
                                temp_724 = temp_652;
                                temp_725 = temp_637;
                                temp_726 = ((-(temp_724)) + 1.0) * temp_556;
                                temp_505 = temp_711;
                                temp_515 = temp_712;
                                temp_516 = temp_713;
                                temp_517 = temp_714;
                                temp_495 = temp_715;
                                temp_496 = temp_716;
                                temp_497 = temp_717;
                                temp_518 = temp_718;
                                temp_447 = temp_719;
                                temp_449 = temp_720;
                                temp_450 = temp_721;
                                temp_451 = temp_722;
                                temp_452 = temp_726;
                                temp_453 = temp_723;
                                temp_454 = temp_726;
                                temp_526 = true;
                                temp_455 = floatBitsToInt(temp_544 * ((-(temp_625)) + 1.0));
                                temp_519 = temp_725;
                            }
                        }
                        temp_727 = temp_505;
                        temp_728 = temp_515;
                        temp_729 = temp_516;
                        temp_730 = temp_517;
                        temp_731 = temp_495;
                        temp_732 = temp_496;
                        temp_733 = temp_497;
                        temp_734 = temp_518;
                        temp_735 = temp_447;
                        temp_736 = temp_448;
                        temp_737 = temp_449;
                        temp_738 = temp_450;
                        temp_739 = temp_451;
                        temp_740 = temp_452;
                        temp_741 = temp_453;
                        temp_742 = temp_454;
                        temp_743 = temp_526;
                        temp_744 = temp_455;
                        temp_745 = temp_519;
                        temp_458 = temp_727;
                        temp_459 = temp_728;
                        temp_460 = temp_729;
                        temp_461 = temp_730;
                        temp_462 = temp_731;
                        temp_463 = temp_732;
                        temp_464 = temp_733;
                        temp_465 = temp_734;
                        temp_466 = temp_735;
                        temp_467 = temp_736;
                        temp_468 = temp_737;
                        temp_469 = temp_738;
                        temp_470 = temp_739;
                        temp_471 = temp_740;
                        temp_472 = temp_741;
                        temp_474 = intBitsToFloat(temp_744);
                        temp_476 = temp_745;
                        if (temp_743)
                        {
                            temp_456 = max(intBitsToFloat(temp_429), intBitsToFloat(temp_744));
                            temp_457 = min((-(temp_742)) + 1.0, temp_431);
                        }
                        temp_746 = floatBitsToInt(temp_456);
                        temp_747 = temp_457;
                        temp_473 = temp_746;
                        temp_475 = temp_747;
                    }
                }
                temp_748 = temp_458;
                temp_749 = temp_459;
                temp_750 = temp_460;
                temp_751 = temp_461;
                temp_752 = temp_462;
                temp_753 = temp_463;
                temp_754 = temp_464;
                temp_755 = temp_465;
                temp_756 = temp_466;
                temp_757 = temp_467;
                temp_758 = temp_468;
                temp_759 = temp_469;
                temp_760 = temp_470;
                temp_761 = temp_471;
                temp_762 = temp_472;
                temp_763 = temp_473;
                temp_764 = floatBitsToInt(temp_474);
                temp_765 = temp_475;
                temp_766 = temp_476;
                temp_376 = temp_748;
                temp_377 = temp_749;
                temp_378 = temp_750;
                temp_379 = temp_751;
                temp_380 = temp_752;
                temp_381 = temp_753;
                temp_382 = temp_754;
                temp_383 = temp_755;
                temp_384 = temp_756;
                temp_237 = temp_757;
                temp_405 = temp_758;
                temp_406 = temp_759;
                temp_407 = temp_760;
                temp_408 = temp_761;
                temp_409 = temp_762;
                temp_410 = intBitsToFloat(temp_763);
                temp_411 = temp_764;
                temp_412 = temp_765;
                temp_385 = temp_766;
                temp_387 = temp_752;
                temp_388 = temp_753;
                temp_389 = temp_754;
                temp_390 = temp_766;
                if (temp_439 >= floatBitsToInt(temp_399))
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
            temp_386 = intBitsToFloat(temp_763);
            temp_403 = temp_765;
        }
        temp_768 = temp_386;
        temp_769 = temp_403;
        temp_770 = temp_387;
        temp_771 = temp_388;
        temp_772 = temp_389;
        temp_773 = temp_390;
        temp_391 = temp_768;
        temp_397 = temp_769;
        temp_392 = temp_770;
        temp_393 = temp_771;
        temp_394 = temp_772;
        temp_395 = temp_773;
    }
    temp_774 = temp_391;
    temp_775 = temp_397;
    temp_776 = temp_392;
    temp_777 = temp_393;
    temp_778 = temp_394;
    temp_779 = temp_395;
    temp_780 = 1.0 / (fma(temp_164, fp_c3.data[40].z, fma(temp_163, fp_c3.data[40].x, temp_162 * fp_c3.data[40].y)) + fp_c3.data[40].w);
    temp_781 = 1.0 / (fma(temp_164, fp_c3.data[37].z, fma(temp_163, fp_c3.data[37].x, temp_162 * fp_c3.data[37].y)) + fp_c3.data[37].w);
    temp_782 = texture(fp_t_tcb_24, vec2((fma(temp_164, fp_c3.data[38].z, fma(temp_163, fp_c3.data[38].x, temp_162 * fp_c3.data[38].y)) + fp_c3.data[38].w) * temp_780, (fma(temp_164, fp_c3.data[39].z, fma(temp_163, fp_c3.data[39].x, temp_162 * fp_c3.data[39].y)) + fp_c3.data[39].w) * temp_780)).x;
    temp_783 = texture(fp_t_tcb_22, vec2((fma(temp_164, fp_c3.data[35].z, fma(temp_163, fp_c3.data[35].x, temp_162 * fp_c3.data[35].y)) + fp_c3.data[35].w) * temp_781, (fma(temp_164, fp_c3.data[36].z, fma(temp_163, fp_c3.data[36].x, temp_162 * fp_c3.data[36].y)) + fp_c3.data[36].w) * temp_781)).x;
    temp_784 = (min(max(0, int(trunc(log2(max(temp_24 * fp_c3.data[151].x, 1.0)) * 0.693147182 * fp_c3.data[150].w))), floatBitsToInt(fp_c3.data[149].z) + -1) * floatBitsToInt(fp_c3.data[148].y) + min(max(0, int(trunc(temp_12 * float(floatBitsToInt(fp_c3.data[148].x))))), floatBitsToInt(fp_c3.data[148].x) + -1) * floatBitsToInt(fp_c3.data[149].y) + min(max(0, int(trunc(temp_11 * float(floatBitsToInt(fp_c3.data[149].y))))), floatBitsToInt(fp_c3.data[149].y) + -1)) * floatBitsToInt(fp_c3.data[148].w) + floatBitsToInt(fp_c3.data[148].z) << 2;
    temp_785 = (-(clamp(fma(clamp(0.0 + temp_121, 0.0, 1.0), -0.5, 0.5), 0.0, 1.0))) + 1.0;
    temp_786 = temp_195 * 0.0199999996;
    temp_787 = clamp(0.0 + temp_195, 0.0, 1.0);
    temp_788 = clamp(fma(clamp(((-(temp_24)) + (-(fp_c6.data[61].x))) * fp_c6.data[61].y, 0.0, 1.0) * fp_c3.data[41].x, (-(temp_783)) + 1.0, ((-(temp_782)) + 1.0) * fp_c3.data[41].y), 0.0, 1.0);
    temp_789 = min(int(fp_s0.data[int(uint(temp_784) >> 2)]), floatBitsToInt(fp_c6.data[113].x)) + 1;
    temp_790 = (-(temp_788)) + 1.0;
    temp_791 = temp_789 > 0;
    temp_792 = clamp(0.0 + fma((-(temp_220)), temp_186, fma((-(temp_222)), temp_184, (-(temp_221 * temp_183)))), 0.0, 1.0);
    temp_793 = temp_788;
    temp_794 = temp_790;
    temp_795 = intBitsToFloat(temp_784);
    temp_796 = temp_776;
    temp_797 = temp_777;
    temp_798 = temp_778;
    temp_799 = temp_779;
    if (!temp_791)
    {
        temp_793 = 0.0;
        temp_794 = 0.0;
        temp_795 = 0.0;
    }
    temp_800 = temp_793;
    temp_801 = temp_794;
    temp_802 = temp_795;
    temp_803 = temp_800;
    temp_804 = temp_801;
    temp_805 = temp_802;
    if (!(!temp_791))
    {
        temp_806 = 0;
        temp_807 = 0;
        temp_808 = 0.0;
        temp_809 = 0.0;
        temp_810 = 0.0;
        temp_811 = 0.0;
        temp_812 = 0.0;
        temp_813 = 0.0;
        temp_814 = 0.0;
        temp_815 = 0;
        temp_816 = 0;
        temp_817 = 0.0;
        temp_818 = 0;
        temp_819 = 0;
        temp_820 = 0.0;
        temp_821 = 0;
        temp_822 = 0.0;
        temp_823 = 0.0;
        temp_824 = 0.0;
        temp_825 = 0.0;
        temp_826 = 0.0;
        temp_827 = 0.0;
        do
        {
            temp_828 = temp_806;
            temp_829 = temp_807;
            temp_830 = temp_808;
            temp_831 = temp_809;
            temp_832 = temp_810;
            temp_833 = temp_811;
            temp_834 = temp_812;
            temp_835 = temp_813;
            temp_836 = temp_796;
            temp_837 = temp_797;
            temp_838 = temp_798;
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
            temp_850 = temp_825;
            temp_851 = temp_826;
            temp_852 = temp_827;
            temp_853 = temp_799;
            temp_854 = temp_828 != 0;
            temp_855 = temp_830;
            temp_856 = temp_829;
            temp_857 = temp_832;
            temp_858 = temp_833;
            temp_859 = temp_834;
            temp_860 = temp_835;
            temp_861 = temp_836;
            temp_862 = temp_837;
            temp_863 = temp_838;
            temp_864 = temp_839;
            temp_865 = intBitsToFloat(temp_840);
            temp_866 = intBitsToFloat(temp_841);
            temp_867 = temp_842;
            temp_868 = intBitsToFloat(temp_843);
            temp_869 = intBitsToFloat(temp_844);
            temp_870 = temp_845;
            temp_871 = intBitsToFloat(temp_846);
            temp_872 = temp_847;
            temp_873 = temp_848;
            temp_874 = temp_849;
            temp_875 = temp_853;
            temp_876 = temp_850;
            temp_877 = temp_851;
            temp_878 = temp_852;
            if (!temp_854)
            {
                temp_879 = (-(temp_222)) + (-(fp_c6.data[23].y));
                temp_880 = (-(temp_221)) + (-(fp_c6.data[23].x));
                temp_881 = (-(temp_220)) + (-(fp_c6.data[23].z));
                temp_882 = inversesqrt(fma(temp_881, temp_881, fma(temp_880, temp_880, temp_879 * temp_879)));
                temp_883 = temp_879 * temp_882;
                temp_884 = temp_880 * temp_882;
                temp_885 = temp_881 * temp_882;
                temp_857 = temp_107;
                temp_858 = 1.0;
                temp_859 = clamp(fma(temp_186, temp_885, fma(temp_183, temp_884, temp_184 * temp_883)), 0.0, 1.0);
                temp_860 = clamp(fma(temp_186, (-(fp_c6.data[23].z)), fma(temp_183, (-(fp_c6.data[23].x)), temp_184 * (-(fp_c6.data[23].y)))), 0.0, 1.0);
                temp_886 = 1;
                temp_873 = temp_792;
                temp_874 = clamp(fma(temp_885, (-(fp_c6.data[23].z)), fma(temp_884, (-(fp_c6.data[23].x)), temp_883 * (-(fp_c6.data[23].y)))), 0.0, 1.0);
                temp_887 = clamp(fma(min(min((-(max(temp_205, temp_774))) + 1.0, 1.0), 1.0), temp_790, fp_c7.data[0].z), 0.0, 1.0) * fp_c7.data[0].y;
                temp_888 = temp_105;
                temp_889 = temp_106;
            }
            else
            {
                temp_890 = int(fp_s0.data[int(uint(temp_784 + 4) >> 2)]) + 0x3FFFFFFF + temp_828 + floatBitsToInt(fp_c3.data[149].x) << 2;
                temp_891 = temp_890 + floatBitsToInt(fp_c0.data[81].x);
                temp_892 = uintBitsToFloat(fp_s0.data[int(uint(temp_890) >> 2)]);
                temp_893 = uintBitsToFloat(fp_s1.data[int(uint(floatBitsToInt(temp_892) * 96 + 16) >> 2)]);
                temp_894 = floatBitsToInt(temp_893) != 5;
                temp_895 = intBitsToFloat(floatBitsToInt(fp_c0.data[81].y) + (uint(temp_891) < uint(temp_890) ? 1 : 0));
                temp_896 = intBitsToFloat(temp_891);
                if (!temp_894)
                {
                    temp_895 = temp_830;
                    temp_855 = temp_831;
                    temp_856 = 0;
                    temp_896 = intBitsToFloat(temp_829);
                }
                temp_897 = temp_895;
                temp_898 = temp_855;
                temp_899 = temp_856;
                temp_900 = temp_896;
                temp_886 = temp_899;
                temp_887 = temp_898;
                temp_888 = temp_900;
                temp_889 = temp_897;
                if (!(!temp_894))
                {
                    temp_901 = floatBitsToInt(temp_892) * 96 + 32;
                    temp_902 = temp_901 + 16;
                    temp_903 = temp_901 + 32;
                    temp_904 = temp_901 + 48;
                    temp_905 = uintBitsToFloat(fp_s1.data[int(uint(temp_901 + 64 + 4) >> 2)]);
                    temp_906 = uintBitsToFloat(fp_s1.data[int(uint(temp_901) >> 2)]);
                    temp_907 = uintBitsToFloat(fp_s1.data[int(uint(temp_901 + 4) >> 2)]);
                    temp_908 = uintBitsToFloat(fp_s1.data[int(uint(temp_901 + 8) >> 2)]);
                    temp_909 = uintBitsToFloat(fp_s1.data[int(uint(temp_901 + 12) >> 2)]);
                    temp_910 = uintBitsToFloat(fp_s1.data[int(uint(temp_902) >> 2)]);
                    temp_911 = uintBitsToFloat(fp_s1.data[int(uint(temp_902 + 4) >> 2)]);
                    temp_912 = uintBitsToFloat(fp_s1.data[int(uint(temp_902 + 8) >> 2)]);
                    temp_913 = uintBitsToFloat(fp_s1.data[int(uint(temp_902 + 12) >> 2)]);
                    temp_914 = uintBitsToFloat(fp_s1.data[int(uint(temp_903) >> 2)]);
                    temp_915 = uintBitsToFloat(fp_s1.data[int(uint(temp_903 + 4) >> 2)]);
                    temp_916 = uintBitsToFloat(fp_s1.data[int(uint(temp_903 + 8) >> 2)]);
                    temp_917 = uintBitsToFloat(fp_s1.data[int(uint(temp_903 + 12) >> 2)]);
                    temp_918 = uintBitsToFloat(fp_s1.data[int(uint(temp_904 + 4) >> 2)]);
                    temp_919 = uintBitsToFloat(fp_s1.data[int(uint(temp_904 + 8) >> 2)]);
                    temp_920 = uintBitsToFloat(fp_s1.data[int(uint(temp_904 + 12) >> 2)]);
                    temp_921 = temp_913;
                    temp_922 = temp_917;
                    temp_857 = temp_908;
                    temp_861 = floatBitsToInt(temp_918);
                    temp_862 = floatBitsToInt(temp_919);
                    temp_863 = floatBitsToInt(temp_920);
                    temp_888 = temp_906;
                    temp_889 = temp_907;
                    if (!(floatBitsToInt(temp_893) != 0))
                    {
                        temp_923 = temp_40 + (-(temp_911));
                        temp_924 = temp_14 + (-(temp_910));
                        temp_925 = temp_16 + (-(temp_912));
                        temp_926 = fma(temp_925, temp_925, fma(temp_924, temp_924, temp_923 * temp_923));
                        temp_927 = temp_923 * inversesqrt(temp_926);
                        temp_928 = temp_924 * inversesqrt(temp_926);
                        temp_929 = temp_925 * inversesqrt(temp_926);
                        temp_930 = (-(temp_222)) + (-(temp_927));
                        temp_931 = (-(temp_221)) + (-(temp_928));
                        temp_932 = (-(temp_220)) + (-(temp_929));
                        temp_933 = temp_930 * temp_930;
                        temp_934 = inversesqrt(fma(temp_932, temp_932, fma(temp_931, temp_931, temp_933)));
                        temp_935 = temp_909 * sqrt(temp_926) * (temp_909 * sqrt(temp_926));
                        temp_936 = clamp(fma(temp_186, (-(temp_929)), fma(temp_183, (-(temp_928)), temp_184 * (-(temp_927)))), 0.0, 1.0);
                        temp_937 = temp_930 * temp_934;
                        temp_938 = temp_931 * temp_934;
                        temp_939 = temp_932 * temp_934;
                        temp_940 = temp_927 * (-(temp_937));
                        temp_941 = fma(temp_183, temp_938, temp_184 * temp_937);
                        temp_942 = clamp(fma((-(temp_935)), temp_935, 1.0), 0.0, 1.0) * clamp(fma((-(temp_935)), temp_935, 1.0), 0.0, 1.0) * (1.0 / fma(temp_916, temp_926, fma(temp_915, sqrt(temp_926), temp_914)));
                        temp_943 = clamp(fma((-(temp_929)), temp_939, fma((-(temp_928)), temp_938, temp_940)), 0.0, 1.0);
                        temp_944 = clamp(fma(temp_186, temp_939, temp_941), 0.0, 1.0);
                        temp_858 = temp_942;
                        temp_859 = temp_944;
                        temp_860 = temp_936;
                        temp_861 = floatBitsToInt(temp_941);
                        temp_862 = floatBitsToInt(temp_934);
                        temp_863 = floatBitsToInt(temp_933);
                        temp_864 = temp_944;
                        temp_865 = temp_906;
                        temp_866 = temp_907;
                        temp_867 = temp_908;
                        temp_868 = 1.0;
                        temp_869 = temp_792;
                        temp_870 = temp_936;
                        temp_871 = temp_943;
                        temp_872 = temp_942;
                        temp_886 = 1;
                        temp_873 = temp_792;
                        temp_874 = temp_943;
                        temp_887 = 1.0;
                        temp_875 = floatBitsToInt(temp_940);
                    }
                    else if (!(floatBitsToInt(temp_893) != 1))
                    {
                        temp_945 = temp_40 + (-(temp_911));
                        temp_946 = temp_14 + (-(temp_910));
                        temp_947 = temp_16 + (-(temp_912));
                        temp_948 = fma(temp_947, temp_947, fma(temp_946, temp_946, temp_945 * temp_945));
                        temp_949 = temp_945 * inversesqrt(temp_948);
                        temp_950 = temp_946 * inversesqrt(temp_948);
                        temp_951 = temp_947 * inversesqrt(temp_948);
                        temp_952 = (-(temp_222)) + (-(temp_949));
                        temp_953 = (-(temp_221)) + (-(temp_950));
                        temp_954 = (-(temp_220)) + (-(temp_951));
                        temp_955 = fma(temp_919, temp_951, fma(uintBitsToFloat(fp_s1.data[int(uint(temp_904) >> 2)]), temp_950, temp_918 * temp_949));
                        temp_956 = clamp(sqrt(temp_948) * (1.0 / temp_905), 0.0, 1.0);
                        temp_957 = !(temp_955 < temp_917);
                        temp_958 = inversesqrt(fma(temp_954, temp_954, fma(temp_953, temp_953, temp_952 * temp_952)));
                        temp_959 = temp_956 * temp_956;
                        temp_960 = temp_959 * temp_959;
                        temp_961 = temp_952 * temp_958;
                        temp_962 = temp_953 * temp_958;
                        temp_963 = temp_954 * temp_958;
                        temp_964 = temp_949;
                        temp_965 = temp_960;
                        temp_966 = floatBitsToInt(temp_960);
                        temp_967 = temp_955;
                        if (!temp_957)
                        {
                            temp_964 = 0.0;
                        }
                        temp_968 = temp_964;
                        temp_969 = temp_968;
                        temp_970 = temp_968;
                        if (!(!temp_957))
                        {
                            temp_971 = !(temp_913 < temp_955);
                            if (temp_971)
                            {
                                temp_921 = temp_913 + (-(temp_917));
                                temp_922 = (-(temp_917)) + temp_955;
                            }
                            temp_972 = temp_921;
                            temp_973 = temp_922;
                            temp_974 = temp_968;
                            temp_975 = temp_973;
                            if (temp_971)
                            {
                                temp_974 = 1.0 / temp_972;
                            }
                            temp_976 = temp_974;
                            if (temp_971)
                            {
                                temp_969 = temp_976;
                            }
                            temp_977 = temp_969;
                            temp_978 = temp_977;
                            if (temp_971)
                            {
                                temp_975 = clamp(temp_973 * temp_977, 0.0, 1.0);
                            }
                            temp_979 = temp_975;
                            if (!temp_971)
                            {
                                temp_978 = 1.0;
                            }
                            temp_980 = temp_978;
                            temp_981 = temp_960;
                            temp_982 = temp_980;
                            if (temp_971)
                            {
                                temp_981 = log2(abs(temp_979));
                            }
                            temp_983 = temp_981;
                            if (temp_971)
                            {
                                temp_965 = temp_983;
                            }
                            temp_984 = temp_965;
                            temp_985 = temp_984;
                            if (temp_971)
                            {
                                temp_985 = temp_920 * temp_984;
                            }
                            temp_986 = temp_985;
                            temp_987 = temp_980;
                            temp_966 = floatBitsToInt(temp_986);
                            if (temp_971)
                            {
                                temp_987 = exp2(temp_986);
                            }
                            temp_988 = temp_987;
                            if (temp_971)
                            {
                                temp_982 = temp_988;
                            }
                            temp_989 = temp_982;
                            temp_970 = temp_989;
                        }
                        temp_990 = temp_966;
                        temp_991 = temp_970;
                        temp_992 = temp_991 > 0.0;
                        temp_993 = fma(temp_183, (-(temp_950)), temp_184 * (-(temp_949)));
                        temp_994 = fma((-(temp_950)), temp_962, temp_949 * (-(temp_961)));
                        temp_995 = clamp(fma(temp_186, (-(temp_951)), temp_993), 0.0, 1.0);
                        temp_996 = clamp(fma((-(temp_951)), temp_963, temp_994), 0.0, 1.0);
                        temp_997 = clamp(fma(temp_186, temp_963, fma(temp_183, temp_962, temp_184 * temp_961)), 0.0, 1.0);
                        temp_861 = floatBitsToInt(temp_993);
                        temp_862 = temp_990;
                        temp_864 = temp_997;
                        temp_865 = temp_906;
                        temp_866 = temp_907;
                        temp_867 = temp_908;
                        temp_870 = temp_995;
                        temp_871 = temp_996;
                        temp_875 = floatBitsToInt(temp_994);
                        if (!temp_992)
                        {
                            temp_967 = 0.0;
                        }
                        temp_998 = temp_967;
                        temp_999 = temp_998;
                        if (!(!temp_992))
                        {
                            temp_1000 = temp_909 * sqrt(temp_948) * (temp_909 * sqrt(temp_948));
                            temp_999 = clamp(fma((-(temp_1000)), temp_1000, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1000)), temp_1000, 1.0), 0.0, 1.0) * (1.0 / fma(temp_916, temp_948, fma(temp_915, sqrt(temp_948), temp_914))) * temp_991;
                        }
                        temp_1001 = temp_999;
                        temp_1002 = (temp_905 != 0.0 ? temp_959 * temp_960 * fma(temp_956, -6.0, 7.0) : 1.0) * temp_1001;
                        temp_858 = temp_1002;
                        temp_859 = temp_997;
                        temp_860 = temp_995;
                        temp_868 = 1.0;
                        temp_869 = temp_792;
                        temp_872 = temp_1002;
                        temp_886 = 1;
                        temp_873 = temp_792;
                        temp_874 = temp_996;
                        temp_887 = 1.0;
                    }
                    else
                    {
                        temp_1003 = temp_223 * temp_223;
                        temp_1004 = fma((-(temp_220)), temp_186, fma((-(temp_222)), temp_184, (-(temp_221 * temp_183))));
                        if (!(floatBitsToInt(temp_893) != 2))
                        {
                            temp_1005 = temp_40 + (-(temp_911));
                            temp_1006 = temp_14 + (-(temp_910));
                            temp_1007 = temp_16 + (-(temp_912));
                            temp_1008 = temp_1004 * 2.0;
                            temp_1009 = fma(temp_183, temp_1008, temp_221);
                            temp_1010 = fma(temp_1007, temp_1007, fma(temp_1006, temp_1006, temp_1005 * temp_1005));
                            temp_1011 = temp_909 * sqrt(temp_1010) * (temp_909 * sqrt(temp_1010));
                            temp_1012 = sqrt(temp_1010) * inversesqrt(temp_1010);
                            temp_1013 = fma(temp_184, temp_1008, temp_222);
                            temp_1014 = fma(temp_186, temp_1008, temp_220);
                            temp_1015 = temp_1006 * temp_1012;
                            temp_1016 = temp_1005 * temp_1012;
                            temp_1017 = temp_1007 * temp_1012;
                            temp_1018 = fma((-(temp_1017)), temp_1014, fma((-(temp_1016)), temp_1013, (-(temp_1015 * temp_1009))));
                            temp_1019 = fma(temp_1013, temp_1018, temp_1016);
                            temp_1020 = fma(temp_1009, temp_1018, temp_1015);
                            temp_1021 = fma(temp_1014, temp_1018, temp_1017);
                            temp_1022 = temp_913 * sqrt(temp_1010);
                            temp_1023 = clamp(0.0 + 1.0 / (temp_913 * sqrt(fma(temp_1021, temp_1021, fma(temp_1020, temp_1020, temp_1019 * temp_1019)))), 0.0, 1.0);
                            temp_1024 = fma(temp_1019, temp_1023, (-(temp_1016)));
                            temp_1025 = fma(temp_1020, temp_1023, (-(temp_1015)));
                            temp_1026 = fma(temp_1021, temp_1023, (-(temp_1017)));
                            temp_1027 = inversesqrt(fma(temp_1026, temp_1026, fma(temp_1025, temp_1025, temp_1024 * temp_1024)));
                            temp_1028 = 1.0 / clamp(fma(1.0 / temp_1022, 0.333333343, temp_1003), 0.0, 1.0);
                            temp_1029 = temp_1024 * temp_1027;
                            temp_1030 = temp_1025 * temp_1027;
                            temp_1031 = temp_1026 * temp_1027;
                            temp_1032 = (-(temp_222)) + temp_1029;
                            temp_1033 = (-(temp_221)) + temp_1030;
                            temp_1034 = (-(temp_220)) + temp_1031;
                            temp_1035 = temp_1032 * temp_1032;
                            temp_1036 = 1.0 / (max(temp_1022, 1.0) * max(temp_1022, 1.0));
                            temp_1037 = inversesqrt(fma(temp_1034, temp_1034, fma(temp_1033, temp_1033, temp_1035)));
                            temp_1038 = clamp(fma(temp_186, temp_1031, fma(temp_183, temp_1030, temp_184 * temp_1029)), 0.0, 1.0);
                            temp_1039 = temp_1032 * temp_1037;
                            temp_1040 = temp_1033 * temp_1037;
                            temp_1041 = temp_1034 * temp_1037;
                            temp_1042 = fma(temp_183, temp_1040, temp_184 * temp_1039);
                            temp_1043 = clamp(fma((-(temp_1011)), temp_1011, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1011)), temp_1011, 1.0), 0.0, 1.0) * (temp_1003 * temp_1028 * (temp_1003 * temp_1028) * temp_1036);
                            temp_1044 = clamp(fma(temp_1031, temp_1041, fma(temp_1030, temp_1040, temp_1029 * temp_1039)), 0.0, 1.0);
                            temp_1045 = clamp(fma(temp_186, temp_1041, temp_1042), 0.0, 1.0);
                            temp_858 = temp_1043;
                            temp_859 = temp_1045;
                            temp_860 = temp_1038;
                            temp_861 = floatBitsToInt(temp_1028);
                            temp_862 = floatBitsToInt(temp_1035);
                            temp_863 = floatBitsToInt(temp_1036);
                            temp_864 = temp_1045;
                            temp_865 = temp_906;
                            temp_866 = temp_907;
                            temp_867 = temp_908;
                            temp_868 = 1.0;
                            temp_869 = temp_792;
                            temp_870 = temp_1038;
                            temp_871 = temp_1044;
                            temp_872 = temp_1043;
                            temp_886 = 1;
                            temp_873 = temp_792;
                            temp_874 = temp_1044;
                            temp_887 = 1.0;
                            temp_875 = floatBitsToInt(temp_1042);
                        }
                        else
                        {
                            temp_1046 = int(min(uint(floatBitsToInt(temp_893) + -100), 4u)) << 2;
                            temp_1047 = uint(temp_1046 + 32) >> 2;
                            temp_1048 = fp_c1.data[int(temp_1047 >> 2)][int(temp_1047) & 3];
                            temp_875 = temp_1046;
                            if (!(floatBitsToInt(temp_1048) == 0x6410))
                            {
                                temp_1049 = floatBitsToInt(temp_1048) == 0x69D0;
                                if (!temp_1049)
                                {
                                    temp_1050 = true;
                                }
                            }
                            if (!temp_1049)
                            {
                                if (!temp_1050)
                                {
                                    temp_1051 = temp_40 + (-(temp_911));
                                    temp_1052 = temp_14 + (-(temp_910));
                                    temp_1053 = temp_16 + (-(temp_912));
                                    temp_1054 = temp_1004 * 2.0;
                                    temp_1055 = fma(temp_183, temp_1054, temp_221);
                                    temp_1056 = fma(temp_184, temp_1054, temp_222);
                                    temp_1057 = fma(temp_186, temp_1054, temp_220);
                                    temp_1058 = fma(temp_1053, temp_1053, fma(temp_1052, temp_1052, temp_1051 * temp_1051));
                                    temp_1059 = temp_909 * sqrt(temp_1058) * (temp_909 * sqrt(temp_1058));
                                    temp_1060 = sqrt(temp_1058) * inversesqrt(temp_1058);
                                    temp_1061 = temp_1052 * temp_1060;
                                    temp_1062 = temp_1051 * temp_1060;
                                    temp_1063 = temp_1053 * temp_1060;
                                    temp_1064 = fma((-(temp_1063)), temp_1057, fma((-(temp_1062)), temp_1056, (-(temp_1061 * temp_1055))));
                                    temp_1065 = fma(temp_1056, temp_1064, temp_1062);
                                    temp_1066 = fma(temp_1055, temp_1064, temp_1061);
                                    temp_1067 = fma(temp_1057, temp_1064, temp_1063);
                                    temp_1068 = clamp(0.0 + 1.0 / (temp_913 * sqrt(fma(temp_1067, temp_1067, fma(temp_1066, temp_1066, temp_1065 * temp_1065)))), 0.0, 1.0);
                                    temp_1069 = fma(temp_1065, temp_1068, (-(temp_1062)));
                                    temp_1070 = fma(temp_1066, temp_1068, (-(temp_1061)));
                                    temp_1071 = fma(temp_1067, temp_1068, (-(temp_1063)));
                                    temp_1072 = 1.0 / clamp(fma(1.0 / (temp_913 * sqrt(temp_1058)), 0.333333343, temp_1003), 0.0, 1.0);
                                    temp_1073 = inversesqrt(fma(temp_1071, temp_1071, fma(temp_1070, temp_1070, temp_1069 * temp_1069)));
                                    temp_1074 = temp_1069 * temp_1073;
                                    temp_1075 = temp_1070 * temp_1073;
                                    temp_1076 = temp_1071 * temp_1073;
                                    temp_1077 = (-(temp_222)) + temp_1074;
                                    temp_1078 = (-(temp_221)) + temp_1075;
                                    temp_1079 = (-(temp_220)) + temp_1076;
                                    temp_1080 = clamp(fma(temp_186, temp_1076, fma(temp_183, temp_1075, temp_184 * temp_1074)), 0.0, 1.0);
                                    temp_1081 = inversesqrt(fma(temp_1079, temp_1079, fma(temp_1078, temp_1078, temp_1077 * temp_1077)));
                                    temp_1082 = clamp(fma((-(temp_1059)), temp_1059, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1059)), temp_1059, 1.0), 0.0, 1.0) * (temp_1003 * temp_1072 * (temp_1003 * temp_1072) * (fma(clamp(fma(temp_32, -0.106382981, 0.148936167), 0.0, 1.0), 0.670000017, 0.0299999993) * (1.0 / fma(max((-(temp_905)) + sqrt(temp_1058), 0.00100000005), max((-(temp_905)) + sqrt(temp_1058), 0.00100000005), 1.0))));
                                    temp_1083 = temp_1077 * temp_1081;
                                    temp_1084 = temp_1078 * temp_1081;
                                    temp_1085 = temp_1079 * temp_1081;
                                    temp_1086 = fma(temp_183, temp_1084, temp_184 * temp_1083);
                                    temp_1087 = clamp(fma(temp_1076, temp_1085, fma(temp_1075, temp_1084, temp_1074 * temp_1083)), 0.0, 1.0);
                                    temp_1088 = clamp(fma(temp_186, temp_1085, temp_1086), 0.0, 1.0);
                                    temp_858 = temp_1082;
                                    temp_859 = temp_1088;
                                    temp_860 = temp_1080;
                                    temp_861 = floatBitsToInt(temp_1086);
                                    temp_862 = floatBitsToInt(temp_1081);
                                    temp_863 = floatBitsToInt(temp_1072);
                                    temp_864 = temp_1088;
                                    temp_865 = temp_906;
                                    temp_866 = temp_907;
                                    temp_867 = temp_908;
                                    temp_868 = 1.0;
                                    temp_869 = temp_792;
                                    temp_870 = temp_1080;
                                    temp_871 = temp_1087;
                                    temp_872 = temp_1082;
                                    temp_886 = 1;
                                    temp_873 = temp_792;
                                    temp_874 = temp_1087;
                                    temp_887 = 1.0;
                                    temp_875 = 0x3F2B851F;
                                }
                            }
                            if (false || temp_1050 || temp_1049)
                            {
                                if (!temp_1050 || temp_1049)
                                {
                                    temp_1049 = false;
                                    temp_857 = 0.0;
                                    temp_858 = 0.0;
                                    temp_859 = 0.0;
                                    temp_860 = 0.0;
                                    temp_864 = 0.0;
                                    temp_865 = 0.0;
                                    temp_866 = 0.0;
                                    temp_867 = 0.0;
                                    temp_868 = 0.0;
                                    temp_869 = 0.0;
                                    temp_870 = 0.0;
                                    temp_871 = 0.0;
                                    temp_872 = 0.0;
                                    temp_886 = 0;
                                    temp_873 = 0.0;
                                    temp_874 = 0.0;
                                    temp_887 = 0.0;
                                    temp_888 = 0.0;
                                    temp_889 = 0.0;
                                }
                                if (false || temp_1050)
                                {
                                    temp_1050 = false;
                                    if (!(!(floatBitsToInt(temp_893) != 103)))
                                    {
                                        temp_857 = temp_842;
                                        temp_858 = temp_847;
                                        temp_859 = temp_839;
                                        temp_860 = temp_845;
                                        temp_886 = 0;
                                        temp_873 = intBitsToFloat(temp_844);
                                        temp_874 = intBitsToFloat(temp_846);
                                        temp_887 = intBitsToFloat(temp_843);
                                        temp_888 = intBitsToFloat(temp_840);
                                        temp_889 = intBitsToFloat(temp_841);
                                    }
                                    else
                                    {
                                        temp_1089 = temp_40 + (-(temp_911));
                                        temp_1090 = temp_14 + (-(temp_910));
                                        temp_1091 = temp_16 + (-(temp_912));
                                        temp_1092 = inversesqrt(fma(temp_1091, temp_1091, fma(temp_1090, temp_1090, temp_1089 * temp_1089)));
                                        temp_1093 = temp_1089 * temp_1092;
                                        temp_1094 = temp_1090 * temp_1092;
                                        temp_1095 = temp_1091 * temp_1092;
                                        temp_1096 = (-(temp_222)) + (-(temp_1093));
                                        temp_1097 = (-(temp_221)) + (-(temp_1094));
                                        temp_1098 = (-(temp_220)) + (-(temp_1095));
                                        temp_1099 = clamp(fma(temp_186, (-(temp_1095)), fma(temp_183, (-(temp_1094)), temp_184 * (-(temp_1093)))), 0.0, 1.0);
                                        temp_1100 = inversesqrt(fma(temp_1098, temp_1098, fma(temp_1097, temp_1097, temp_1096 * temp_1096)));
                                        temp_1101 = temp_1096 * temp_1100;
                                        temp_1102 = temp_1097 * temp_1100;
                                        temp_1103 = temp_1098 * temp_1100;
                                        temp_1104 = clamp(fma((-(temp_1095)), temp_1103, fma((-(temp_1094)), temp_1102, temp_1093 * (-(temp_1101)))), 0.0, 1.0);
                                        temp_1105 = clamp(fma(temp_186, temp_1103, fma(temp_183, temp_1102, temp_184 * temp_1101)), 0.0, 1.0);
                                        temp_858 = 0.0;
                                        temp_859 = temp_1105;
                                        temp_860 = temp_1099;
                                        temp_864 = temp_1105;
                                        temp_865 = temp_906;
                                        temp_866 = temp_907;
                                        temp_867 = temp_908;
                                        temp_868 = 1.0;
                                        temp_869 = temp_792;
                                        temp_870 = temp_1099;
                                        temp_871 = temp_1104;
                                        temp_872 = 0.0;
                                        temp_886 = 1;
                                        temp_873 = temp_792;
                                        temp_874 = temp_1104;
                                        temp_887 = 1.0;
                                    }
                                }
                            }
                        }
                    }
                }
            }
            temp_1106 = temp_857;
            temp_1107 = temp_858;
            temp_1108 = temp_859;
            temp_1109 = temp_860;
            temp_1110 = temp_861;
            temp_1111 = temp_862;
            temp_1112 = temp_863;
            temp_1113 = temp_864;
            temp_1114 = floatBitsToInt(temp_865);
            temp_1115 = floatBitsToInt(temp_866);
            temp_1116 = temp_867;
            temp_1117 = floatBitsToInt(temp_868);
            temp_1118 = floatBitsToInt(temp_869);
            temp_1119 = temp_870;
            temp_1120 = floatBitsToInt(temp_871);
            temp_1121 = temp_872;
            temp_1122 = temp_886;
            temp_1123 = temp_873;
            temp_1124 = temp_874;
            temp_1125 = temp_887;
            temp_1126 = temp_888;
            temp_1127 = temp_889;
            temp_1128 = temp_875;
            temp_810 = temp_1106;
            temp_811 = temp_1107;
            temp_812 = temp_1108;
            temp_813 = temp_1109;
            temp_798 = temp_1112;
            temp_814 = temp_1113;
            temp_815 = temp_1114;
            temp_816 = temp_1115;
            temp_817 = temp_1116;
            temp_818 = temp_1117;
            temp_819 = temp_1118;
            temp_820 = temp_1119;
            temp_821 = temp_1120;
            temp_822 = temp_1121;
            temp_823 = temp_1123;
            temp_824 = temp_1124;
            temp_1129 = temp_1110;
            temp_1130 = temp_1111;
            temp_1131 = temp_1128;
            if (!(!((temp_1122 & 1) != 0)))
            {
                temp_1132 = temp_223 * temp_223;
                temp_1133 = fma(temp_223, 0.5, 0.5) * fma(temp_223, 0.5, 0.5) * 0.5;
                temp_1134 = (-(temp_1133)) + 1.0;
                temp_1135 = 1.0 / fma(temp_1134, temp_1109, temp_1133);
                temp_1136 = temp_854 ? floatBitsToInt(temp_785 * fma(temp_775, 0.800000012, 0.200000003)) : 0x3F800000;
                temp_1137 = max(0.0, temp_1135 * (1.0 / fma(temp_1134, temp_1123, temp_1133)) * 0.25);
                temp_1138 = temp_1125 * (fma(exp2(fma(temp_1124, -5.55472994, -6.98316002) * temp_1124), (-(temp_786)) + temp_787, temp_786) * (temp_1132 * (1.0 / max(fma(fma(temp_1132 * temp_1132, temp_1108, (-(temp_1108))), temp_1108, 1.0), 9.99999997E-07)) * (temp_1132 * (1.0 / max(fma(fma(temp_1132 * temp_1132, temp_1108, (-(temp_1108))), temp_1108, 1.0), 9.99999997E-07))) * 0.318309873 * temp_1137 * temp_1109) * (intBitsToFloat(temp_1136) * temp_1107));
                temp_1129 = floatBitsToInt(temp_1135);
                temp_1130 = floatBitsToInt(temp_1137);
                temp_876 = fma(temp_1126, temp_1138, temp_850);
                temp_877 = fma(temp_1127, temp_1138, temp_851);
                temp_878 = fma(temp_1106, temp_1138, temp_852);
                temp_1131 = temp_1136;
            }
            temp_1139 = temp_1129;
            temp_1140 = temp_1130;
            temp_1141 = temp_876;
            temp_1142 = temp_877;
            temp_1143 = temp_878;
            temp_1144 = temp_1131;
            temp_1145 = temp_828 + 1;
            temp_806 = temp_1145;
            temp_807 = floatBitsToInt(temp_1126);
            temp_808 = temp_1127;
            temp_809 = temp_1125;
            temp_796 = temp_1139;
            temp_797 = temp_1140;
            temp_825 = temp_1141;
            temp_826 = temp_1142;
            temp_827 = temp_1143;
            temp_799 = temp_1144;
            if (temp_1145 >= temp_789)
            {
                temp_1146 = true;
                if (temp_1146)
                {
                    break;
                }
            }
        }
        while (true);
        temp_1146 = false;
        temp_803 = temp_1141;
        temp_804 = temp_1142;
        temp_805 = temp_1143;
    }
    temp_1147 = temp_803;
    temp_1148 = temp_804;
    temp_1149 = temp_805;
    temp_1150 = log2(fp_c6.data[95].x);
    temp_1151 = sqrt(temp_25) * temp_28;
    temp_1152 = 1.0 / fp_c6.data[95].z;
    temp_1153 = 1.0 / (((-(temp_1150)) + log2(fp_c6.data[95].y)) * 0.693147182);
    temp_1154 = gl_FragCoord.y * fp_c3.data[18].w;
    temp_1155 = gl_FragCoord.x * fp_c3.data[18].z;
    temp_1156 = 1.0 / max(abs(temp_74), max(abs(temp_69), abs(temp_146)));
    temp_1157 = texture(fp_t_tcb_16, vec3(temp_1155 * fp_c6.data[96].x, temp_1154 * fp_c6.data[96].y, exp2(log2(abs(((-(temp_1150)) + log2(min(max((-(temp_1151)), fp_c6.data[95].x), fp_c6.data[95].y))) * 0.693147182 * temp_1153)) * temp_1152) * fp_c6.data[96].z)).x;
    temp_1158 = textureLod(fp_t_tcb_26, vec3(temp_69 * temp_1156, temp_146 * temp_1156, temp_74 * (-(temp_1156))), temp_223 * fp_c6.data[97].x).xyzw;
    temp_1159 = fma(temp_32, 0.0500000007, 0.899999976) * fma(temp_32, 0.0500000007, 0.899999976) * (fma(temp_32, 0.0500000007, 0.899999976) * fma(temp_32, 0.0500000007, 0.899999976));
    temp_1160 = clamp(0.0 + min(temp_1159 * fma(temp_1159, 1.89499998, -0.168799996), fma(temp_792, fma(temp_792, fma(temp_792, -5.06899977, 8.40400028), -4.85300016), 0.9903)), 0.0, 1.0);
    temp_1161 = fma(fp_c6.data[94].z, fp_c3.data[0].z, fma(fp_c6.data[94].x, fp_c3.data[0].x, fp_c6.data[94].y * fp_c3.data[0].y));
    temp_1162 = fma(fp_c6.data[94].z, fp_c3.data[1].z, fma(fp_c6.data[94].x, fp_c3.data[1].x, fp_c6.data[94].y * fp_c3.data[1].y));
    temp_1163 = fma(fp_c6.data[94].z, fp_c3.data[2].z, fma(fp_c6.data[94].x, fp_c3.data[2].x, fp_c6.data[94].y * fp_c3.data[2].y));
    temp_1164 = fma(min(fma(in_attr14.z, 0.032271646, fma(in_attr14.x, 0.0843181387, in_attr14.y * 0.165476814)) * (1.0 / uintBitsToFloat(fp_s2.data[35])), 1.0) + -1.0, fp_c6.data[68].x, 1.0);
    temp_1165 = clamp((temp_1157 + max(0.0, (-(temp_1151)) + (-(fp_c6.data[95].y)))) * (1.0 / (-(temp_1151))), 0.0, 1.0);
    if (!(0.0 != fp_c6.data[101].z))
    {
        temp_1166 = clamp(fma(fma(temp_28, temp_1163, fma(temp_27, temp_1161, temp_26 * temp_1162)), -0.5, 0.5), 0.0, 1.0);
        temp_1167 = log2(abs((-(clamp(fma(sqrt(temp_25), fp_c6.data[100].x, (-(fp_c6.data[100].y))), 0.0, 1.0))) + 1.0));
        temp_1168 = texture(fp_t_tcb_28, vec2(fma(sqrt((-(temp_1166)) + 1.0) * 0.636619747, (-(fma(temp_1166, fma(temp_1166, fma(temp_1166, -0.0187292993, 0.0742609948), -0.212114394), 1.57072878))), 1.0), fma(fma(exp2(temp_1167 * fp_c6.data[102].y), (-(fp_c6.data[102].w)) + 1.0, fp_c6.data[102].w), 0.5, 0.5))).xyz;
        temp_1169 = clamp(((-(exp2(temp_1167 * fp_c6.data[102].x))) + 1.0) * fp_c6.data[102].z, 0.0, 1.0);
        temp_1170 = clamp(((-(exp2(log2(abs((-(clamp(fma(sqrt(temp_25), fp_c6.data[101].x, (-(fp_c6.data[101].y))), 0.0, 1.0))) + 1.0)) * fp_c6.data[103].x))) + 1.0) * fma((-(exp2(log2(abs(clamp(0.0 + (-(temp_26)), 0.0, 1.0))) * fp_c6.data[103].z))), fp_c6.data[103].w, 1.0) * fp_c6.data[104].w, 0.0, 1.0);
        temp_1171 = (-(temp_1170)) + 1.0;
        temp_1172 = temp_1169 * temp_1171;
        temp_1173 = fma(temp_1168.x, temp_1172, temp_1170 * fp_c6.data[104].x);
        temp_1174 = fma(temp_1168.y, temp_1172, temp_1170 * fp_c6.data[104].y);
        temp_1175 = fma(temp_1168.z, temp_1172, temp_1170 * fp_c6.data[104].z);
        temp_1176 = temp_1165 * fma((-((-(temp_1169)) + 1.0)), temp_1171, 1.0);
    }
    else
    {
        temp_1177 = fma((-(temp_1162)) + (-(fp_c3.data[1].y)), fp_c6.data[100].z, temp_1162);
        temp_1178 = fma((-(temp_1161)) + (-(fp_c3.data[0].y)), fp_c6.data[100].z, temp_1161);
        temp_1179 = fma((-(temp_1163)) + (-(fp_c3.data[2].y)), fp_c6.data[100].z, temp_1163);
        temp_1180 = inversesqrt(fma(temp_1179, temp_1179, fma(temp_1178, temp_1178, temp_1177 * temp_1177)));
        temp_1181 = fma(temp_28, temp_1179 * temp_1180, fma(temp_27, temp_1178 * temp_1180, temp_26 * (temp_1177 * temp_1180)));
        temp_1182 = clamp(fma(temp_1181, -0.5, 0.5), 0.0, 1.0);
        temp_1183 = texture(fp_t_tcb_28, vec2(fma(sqrt((-(temp_1182)) + 1.0) * 0.636619747, (-(fma(temp_1182, fma(temp_1182, fma(temp_1182, -0.0187292993, 0.0742609948), -0.212114394), 1.57072878))), 1.0), fma(exp2(log2(abs(fma(clamp(0.0 + temp_222, 0.0, 1.0), 0.5, 0.5))) * fp_c6.data[102].y), 0.5, 0.5))).xyz;
        temp_1184 = 1.0 / fp_c6.data[100].x;
        temp_1185 = (1.0 + fp_c6.data[100].y) * temp_1184;
        temp_1186 = temp_1185 * exp2(exp2(log2(abs(1.0 / max(fp_c6.data[102].x, 0.100000001) * 30.0)) * 0.5) * log2(abs(max(0.0, fma((-(temp_1184)), fp_c6.data[100].y, sqrt(temp_25))) * (1.0 / temp_1185)))) * fma(fma(temp_1181, 0.5, 0.5), -1.0 + fp_c6.data[100].w, 1.0) * (fp_c6.data[102].z * 1.17647052);
        temp_1187 = exp2(temp_1186 * -0.000216404267);
        temp_1188 = temp_1165 * clamp(((-(exp2(log2(abs((-(clamp(fma(sqrt(temp_25), fp_c6.data[101].x, (-(fp_c6.data[101].y))), 0.0, 1.0))) + 1.0)) * fp_c6.data[103].x))) + 1.0) * fma((-(exp2(log2(abs(clamp(0.0 + (-(temp_26)), 0.0, 1.0))) * fp_c6.data[103].z))), fp_c6.data[103].w, 1.0) * fp_c6.data[104].w, 0.0, 1.0);
        temp_1189 = 1.0 / min(max((-(temp_1187)) + 1.0, 9.99999975E-05), 1.0);
        temp_1190 = ((-(exp2(temp_1165 * (temp_1186 * -0.000150000007) * 1.44269502))) + 1.0) * 1.33333325;
        temp_1191 = temp_1189 * temp_1190;
        temp_1192 = temp_1183.y * temp_1191;
        temp_1193 = temp_1183.x * temp_1191;
        temp_1194 = temp_1183.z * temp_1190 * temp_1189;
        temp_1195 = fma(temp_1188, (-(temp_1192)) + fp_c6.data[104].y, temp_1192);
        temp_1196 = fma(temp_1188, (-(temp_1193)) + fp_c6.data[104].x, temp_1193);
        temp_1197 = fma(temp_1188, (-(temp_1194)) + fp_c6.data[104].z, temp_1194);
        temp_1198 = fma(temp_1197, 0.114478, fma(temp_1196, 0.298911989, temp_1195 * 0.586610973));
        temp_1199 = temp_1198 > 5.0;
        temp_1200 = temp_1194;
        temp_1201 = temp_1187;
        temp_1202 = temp_1195;
        temp_1203 = temp_1197;
        temp_1176 = fma((-(temp_1187)), (-(temp_1188)) + 1.0, 1.0);
        if (!temp_1199)
        {
            temp_1200 = temp_1196;
        }
        temp_1204 = temp_1200;
        temp_1205 = temp_1204;
        if (!(!temp_1199))
        {
            temp_1206 = temp_1198 + -5.0;
            temp_1207 = abs(temp_1206) > 1.0;
            if (!temp_1207)
            {
                temp_1201 = -0.0 + abs(temp_1206);
            }
            temp_1208 = temp_1201;
            temp_1209 = temp_1208;
            temp_1210 = temp_1208;
            if (temp_1207)
            {
                temp_1209 = 1.0 / abs(temp_1206);
            }
            temp_1211 = temp_1209;
            if (temp_1207)
            {
                temp_1210 = temp_1211;
            }
            temp_1212 = temp_1210;
            temp_1213 = temp_1212 * temp_1212;
            temp_1214 = fma(temp_1213 * fma(temp_1213, fma(temp_1213, -0.823362947, -5.67486715), -6.5655551) * temp_1212, 1.0 / fma(temp_1213, fma(temp_1213, temp_1213 + 11.3353882, 28.8424683), 19.6966705), temp_1212);
            temp_1215 = floatBitsToInt(temp_1214);
            if (temp_1207)
            {
                temp_1215 = floatBitsToInt((-(temp_1214)) + 1.57079637);
            }
            temp_1216 = temp_1215;
            temp_1217 = intBitsToFloat(temp_1216);
            if (!(!(abs(temp_1206) <= intBitsToFloat(0x7F800000))))
            {
                temp_1217 = intBitsToFloat(floatBitsToInt(temp_1206) & 0x80000000 | temp_1216);
            }
            temp_1218 = temp_1217;
            temp_1219 = (temp_1218 + 5.0) * (1.0 / temp_1198);
            temp_1205 = temp_1196 * temp_1219;
            temp_1202 = temp_1195 * temp_1219;
            temp_1203 = temp_1197 * temp_1219;
        }
        temp_1220 = temp_1205;
        temp_1221 = temp_1202;
        temp_1222 = temp_1203;
        temp_1173 = temp_1220;
        temp_1174 = temp_1221;
        temp_1175 = temp_1222;
    }
    temp_1223 = temp_1173;
    temp_1224 = temp_1174;
    temp_1225 = temp_1175;
    temp_1226 = temp_1176;
    temp_1227 = fma(fp_c4.data[4].z, fp_c3.data[2].z, fma(fp_c4.data[4].x, fp_c3.data[2].x, fp_c4.data[4].y * fp_c3.data[2].y)) + fp_c3.data[2].w + fma(in_attr3.z, fp_c3.data[2].z, fma(in_attr3.x, fp_c3.data[2].x, in_attr3.y * fp_c3.data[2].y));
    temp_1228 = clamp(0.0 + temp_1155, 0.0, 1.0) * fp_c6.data[96].x;
    temp_1229 = clamp(0.0 + temp_1154, 0.0, 1.0) * fp_c6.data[96].y;
    temp_1230 = exp2(log2(abs(((-(temp_1150)) + log2(min(max((-(temp_1227)), fp_c6.data[95].x), fp_c6.data[95].y))) * 0.693147182 * temp_1153)) * temp_1152) * fp_c6.data[96].z;
    temp_1231 = texture(fp_t_tcb_14, vec3(temp_1228, temp_1229, temp_1230)).xyz;
    temp_1232 = temp_1231.y;
    temp_1233 = texture(fp_t_tcb_12, vec3(temp_1228, temp_1229, temp_1230)).xyz;
    temp_1234 = texture(fp_t_tcb_1C, vec2(temp_1155, temp_1154)).xyzw;
    temp_1235 = temp_1234.w;
    temp_1236 = temp_785 * temp_775 * fp_c7.data[2].y;
    temp_1237 = temp_19 != 0.0;
    temp_1238 = exp2(log2(abs(temp_1158.w)) * fp_c3.data[64].y);
    temp_1239 = fma(temp_786, (-(temp_1160)) + clamp(fma(temp_792, fma(temp_792, 0.193900004, fma(temp_1159, 1.40400004, -0.522800028)), fma(temp_1159, fma(temp_1159, fma(temp_1159, 2.66100001, -3.60299993), 1.699), 0.604499996)), 0.0, 1.0), temp_787 * temp_1160) * (temp_1238 * fp_c3.data[64].x);
    temp_1240 = clamp(temp_1227 * (-(1.0 / fp_c6.data[95].x)), 0.0, 1.0);
    temp_1241 = fma(fma(temp_197, temp_193, temp_219), fp_c5.data[26].z, fma(temp_1164, temp_1158.x * temp_1239 * temp_1236, temp_1147));
    temp_1242 = fma(fma(temp_197, temp_152 * fp_c5.data[8].y, temp_219), fp_c5.data[26].z, fma(temp_1164, temp_1158.y * temp_1239 * temp_1236, temp_1148));
    temp_1243 = fma(fma(temp_197, temp_151.z * fp_c5.data[8].z, temp_219), fp_c5.data[26].z, fma(temp_1164, temp_1158.z * temp_1239 * temp_1236, temp_1149));
    temp_1244 = fma((-(temp_1241)) + temp_1223, temp_1226, temp_1241);
    temp_1245 = fma((-(temp_1242)) + temp_1224, temp_1226, temp_1242);
    temp_1246 = fma((-(temp_1243)) + temp_1225, temp_1226, temp_1243);
    temp_1247 = temp_1232;
    temp_1248 = temp_1238;
    if (!temp_1237)
    {
        temp_1247 = temp_1245 * 0.586610973;
    }
    temp_1249 = temp_1247;
    temp_1250 = temp_1249;
    if (!temp_1237)
    {
        temp_1250 = fma(temp_1244, 0.298911989, temp_1249);
    }
    temp_1251 = temp_1250;
    temp_1252 = temp_1251;
    if (!temp_1237)
    {
        temp_1248 = fma(temp_1246, 0.114478, temp_1251);
    }
    temp_1253 = temp_1248;
    if (temp_1237)
    {
        temp_1252 = 1.0;
    }
    temp_1254 = temp_1252;
    temp_1255 = temp_1254;
    if (!temp_1237)
    {
        temp_1255 = (-(clamp(temp_1253 * 0.100000001, 0.0, 1.0))) + 1.0;
    }
    temp_1256 = temp_1255;
    out_attr0.x = fma(fma((-(temp_1244)) + fma(temp_1244, exp2((-(temp_1231.x * temp_1240))), temp_1233.x * temp_1240), temp_1256, temp_1244), temp_1235, temp_1234.x);
    out_attr0.y = fma(fma((-(temp_1245)) + fma(temp_1245, exp2((-(temp_1232 * temp_1240))), temp_1233.y * temp_1240), temp_1256, temp_1245), temp_1235, temp_1234.y);
    out_attr0.z = fma(fma((-(temp_1246)) + fma(temp_1246, exp2((-(temp_1231.z * temp_1240))), temp_1233.z * temp_1240), temp_1256, temp_1246), temp_1235, temp_1234.z);
    out_attr0.w = fp_c5.data[26].w * fp_c4.data[6].x;
    return;
}
