// Replacement for Zelda's pixel shader f8c0632b903406a8, one of the Model shaders with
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
    bool temp_113;
    precise float temp_114;
    bool temp_115;
    int temp_116;
    int temp_117;
    bool temp_118;
    int temp_119;
    int temp_120;
    int temp_121;
    int temp_122;
    precise float temp_123;
    int temp_124;
    precise float temp_125;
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
    int temp_144;
    int temp_145;
    precise float temp_146;
    precise float temp_147;
    precise float temp_148;
    precise float temp_149;
    int temp_150;
    int temp_151;
    int temp_152;
    int temp_153;
    precise float temp_154;
    precise float temp_155;
    precise float temp_156;
    int temp_157;
    int temp_158;
    int temp_159;
    int temp_160;
    precise float temp_161;
    precise float temp_162;
    precise float temp_163;
    precise vec3 temp_164;
    precise float temp_165;
    precise float temp_166;
    precise vec3 temp_167;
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
    bool temp_219;
    precise float temp_220;
    precise float temp_221;
    precise float temp_222;
    precise float temp_223;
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
    int temp_238;
    int temp_239;
    int temp_240;
    int temp_241;
    int temp_242;
    int temp_243;
    int temp_244;
    int temp_245;
    precise float temp_246;
    int temp_247;
    precise float temp_248;
    precise float temp_249;
    bool temp_250;
    precise float temp_251;
    precise float temp_252;
    precise float temp_253;
    precise float temp_254;
    precise float temp_255;
    precise float temp_256;
    precise float temp_257;
    precise float temp_258;
    int temp_259;
    precise float temp_260;
    precise float temp_261;
    precise float temp_262;
    precise float temp_263;
    int temp_264;
    int temp_265;
    int temp_266;
    precise float temp_267;
    int temp_268;
    int temp_269;
    precise float temp_270;
    precise float temp_271;
    precise float temp_272;
    int temp_273;
    precise float temp_274;
    int temp_275;
    int temp_276;
    bool temp_277;
    bool temp_278;
    bool temp_279;
    precise float temp_280;
    bool temp_281;
    precise float temp_282;
    precise float temp_283;
    precise float temp_284;
    precise float temp_285;
    precise float temp_286;
    int temp_287;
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
    precise float temp_301;
    precise float temp_302;
    precise float temp_303;
    precise float temp_304;
    precise float temp_305;
    bool temp_306;
    precise float temp_307;
    precise float temp_308;
    precise float temp_309;
    int temp_310;
    precise float temp_311;
    int temp_312;
    precise float temp_313;
    int temp_314;
    int temp_315;
    bool temp_316;
    bool temp_317;
    bool temp_318;
    bool temp_319;
    precise float temp_320;
    precise float temp_321;
    precise float temp_322;
    precise float temp_323;
    precise float temp_324;
    precise float temp_325;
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
    int temp_336;
    precise float temp_337;
    precise float temp_338;
    bool temp_339;
    precise float temp_340;
    bool temp_341;
    precise float temp_342;
    precise float temp_343;
    bool temp_344;
    precise float temp_345;
    precise float temp_346;
    precise float temp_347;
    int temp_348;
    bool temp_349;
    bool temp_350;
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
    int temp_366;
    int temp_367;
    bool temp_368;
    precise float temp_369;
    precise float temp_370;
    int temp_371;
    int temp_372;
    int temp_373;
    int temp_374;
    int temp_375;
    int temp_376;
    int temp_377;
    bool temp_378;
    int temp_379;
    precise float temp_380;
    int temp_381;
    bool temp_382;
    precise float temp_383;
    int temp_384;
    int temp_385;
    int temp_386;
    int temp_387;
    int temp_388;
    int temp_389;
    int temp_390;
    bool temp_391;
    int temp_392;
    int temp_393;
    precise float temp_394;
    int temp_395;
    int temp_396;
    int temp_397;
    int temp_398;
    precise float temp_399;
    int temp_400;
    int temp_401;
    int temp_402;
    int temp_403;
    precise float temp_404;
    precise float temp_405;
    int temp_406;
    precise float temp_407;
    bool temp_408;
    precise float temp_409;
    precise float temp_410;
    precise float temp_411;
    int temp_412;
    int temp_413;
    int temp_414;
    int temp_415;
    int temp_416;
    precise float temp_417;
    int temp_418;
    int temp_419;
    precise float temp_420;
    precise float temp_421;
    precise float temp_422;
    int temp_423;
    int temp_424;
    int temp_425;
    int temp_426;
    int temp_427;
    int temp_428;
    int temp_429;
    int temp_430;
    bool temp_431;
    int temp_432;
    int temp_433;
    int temp_434;
    int temp_435;
    int temp_436;
    precise float temp_437;
    int temp_438;
    int temp_439;
    precise float temp_440;
    int temp_441;
    precise float temp_442;
    int temp_443;
    precise float temp_444;
    int temp_445;
    int temp_446;
    precise float temp_447;
    precise float temp_448;
    precise float temp_449;
    int temp_450;
    int temp_451;
    bool temp_452;
    int temp_453;
    int temp_454;
    int temp_455;
    precise float temp_456;
    int temp_457;
    int temp_458;
    int temp_459;
    int temp_460;
    int temp_461;
    int temp_462;
    int temp_463;
    precise float temp_464;
    int temp_465;
    int temp_466;
    precise float temp_467;
    precise float temp_468;
    precise float temp_469;
    int temp_470;
    int temp_471;
    int temp_472;
    int temp_473;
    int temp_474;
    int temp_475;
    int temp_476;
    bool temp_477;
    int temp_478;
    int temp_479;
    int temp_480;
    int temp_481;
    int temp_482;
    precise float temp_483;
    int temp_484;
    int temp_485;
    precise float temp_486;
    int temp_487;
    precise float temp_488;
    int temp_489;
    int temp_490;
    int temp_491;
    precise float temp_492;
    int temp_493;
    precise float temp_494;
    precise float temp_495;
    precise float temp_496;
    precise float temp_497;
    precise float temp_498;
    precise float temp_499;
    precise float temp_500;
    precise float temp_501;
    int temp_502;
    int temp_503;
    int temp_504;
    int temp_505;
    int temp_506;
    int temp_507;
    int temp_508;
    int temp_509;
    precise float temp_510;
    precise float temp_511;
    precise float temp_512;
    precise float temp_513;
    precise float temp_514;
    bool temp_515;
    int temp_516;
    bool temp_517;
    int temp_518;
    bool temp_519;
    bool temp_520;
    precise float temp_521;
    precise float temp_522;
    precise float temp_523;
    int temp_524;
    int temp_525;
    int temp_526;
    int temp_527;
    bool temp_528;
    int temp_529;
    int temp_530;
    int temp_531;
    int temp_532;
    int temp_533;
    bool temp_534;
    int temp_535;
    bool temp_536;
    uint temp_537;
    precise float temp_538;
    uint temp_539;
    precise float temp_540;
    bool temp_541;
    bool temp_542;
    precise float temp_543;
    precise float temp_544;
    bool temp_545;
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
    precise float temp_558;
    precise float temp_559;
    precise float temp_560;
    int temp_561;
    int temp_562;
    int temp_563;
    int temp_564;
    int temp_565;
    int temp_566;
    int temp_567;
    bool temp_568;
    bool temp_569;
    precise float temp_570;
    bool temp_571;
    bool temp_572;
    bool temp_573;
    precise float temp_574;
    precise float temp_575;
    uint temp_576;
    precise float temp_577;
    bool temp_578;
    bool temp_579;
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
    precise float temp_593;
    precise float temp_594;
    precise float temp_595;
    precise float temp_596;
    precise float temp_597;
    precise float temp_598;
    precise float temp_599;
    precise float temp_600;
    precise float temp_601;
    bool temp_602;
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
    precise float temp_620;
    precise float temp_621;
    precise float temp_622;
    precise float temp_623;
    precise float temp_624;
    precise float temp_625;
    precise float temp_626;
    precise float temp_627;
    precise float temp_628;
    precise float temp_629;
    int temp_630;
    int temp_631;
    int temp_632;
    int temp_633;
    int temp_634;
    int temp_635;
    int temp_636;
    int temp_637;
    int temp_638;
    precise float temp_639;
    precise float temp_640;
    int temp_641;
    precise float temp_642;
    int temp_643;
    int temp_644;
    int temp_645;
    int temp_646;
    int temp_647;
    int temp_648;
    int temp_649;
    int temp_650;
    int temp_651;
    int temp_652;
    bool temp_653;
    precise float temp_654;
    precise float temp_655;
    precise float temp_656;
    precise float temp_657;
    precise float temp_658;
    precise float temp_659;
    precise float temp_660;
    precise float temp_661;
    precise float temp_662;
    precise float temp_663;
    precise float temp_664;
    precise float temp_665;
    precise float temp_666;
    precise float temp_667;
    bool temp_668;
    bool temp_669;
    precise float temp_670;
    uint temp_671;
    precise float temp_672;
    bool temp_673;
    bool temp_674;
    precise float temp_675;
    precise float temp_676;
    precise float temp_677;
    precise float temp_678;
    precise float temp_679;
    precise float temp_680;
    precise float temp_681;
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
    bool temp_696;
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
    precise float temp_713;
    precise float temp_714;
    precise float temp_715;
    precise float temp_716;
    precise float temp_717;
    precise float temp_718;
    precise float temp_719;
    precise float temp_720;
    precise float temp_721;
    precise float temp_722;
    precise float temp_723;
    precise float temp_724;
    precise float temp_725;
    bool temp_726;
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
    int temp_740;
    precise float temp_741;
    int temp_742;
    int temp_743;
    int temp_744;
    int temp_745;
    int temp_746;
    int temp_747;
    int temp_748;
    int temp_749;
    bool temp_750;
    int temp_751;
    int temp_752;
    int temp_753;
    int temp_754;
    int temp_755;
    precise float temp_756;
    int temp_757;
    int temp_758;
    precise float temp_759;
    bool temp_760;
    int temp_761;
    int temp_762;
    precise float temp_763;
    int temp_764;
    int temp_765;
    int temp_766;
    int temp_767;
    int temp_768;
    int temp_769;
    int temp_770;
    bool temp_771;
    int temp_772;
    int temp_773;
    int temp_774;
    int temp_775;
    int temp_776;
    precise float temp_777;
    int temp_778;
    int temp_779;
    precise float temp_780;
    int temp_781;
    precise float temp_782;
    int temp_783;
    bool temp_784;
    precise float temp_785;
    precise float temp_786;
    int temp_787;
    int temp_788;
    int temp_789;
    int temp_790;
    precise float temp_791;
    precise float temp_792;
    int temp_793;
    int temp_794;
    int temp_795;
    int temp_796;
    precise float temp_797;
    precise float temp_798;
    precise float temp_799;
    precise float temp_800;
    int temp_801;
    precise float temp_802;
    precise float temp_803;
    precise float temp_804;
    precise float temp_805;
    precise float temp_806;
    int temp_807;
    bool temp_808;
    precise float temp_809;
    precise float temp_810;
    precise float temp_811;
    precise float temp_812;
    int temp_813;
    int temp_814;
    int temp_815;
    int temp_816;
    precise float temp_817;
    precise float temp_818;
    precise float temp_819;
    precise float temp_820;
    precise float temp_821;
    precise float temp_822;
    int temp_823;
    precise float temp_824;
    precise float temp_825;
    precise float temp_826;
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
    int temp_839;
    precise float temp_840;
    precise float temp_841;
    precise float temp_842;
    precise float temp_843;
    precise float temp_844;
    int temp_845;
    int temp_846;
    precise float temp_847;
    precise float temp_848;
    precise float temp_849;
    precise float temp_850;
    precise float temp_851;
    precise float temp_852;
    precise float temp_853;
    precise float temp_854;
    int temp_855;
    int temp_856;
    int temp_857;
    precise float temp_858;
    int temp_859;
    int temp_860;
    int temp_861;
    precise float temp_862;
    int temp_863;
    int temp_864;
    int temp_865;
    precise float temp_866;
    precise float temp_867;
    precise float temp_868;
    precise float temp_869;
    precise float temp_870;
    bool temp_871;
    precise float temp_872;
    precise float temp_873;
    int temp_874;
    precise float temp_875;
    int temp_876;
    precise float temp_877;
    precise float temp_878;
    precise float temp_879;
    int temp_880;
    int temp_881;
    int temp_882;
    precise float temp_883;
    precise float temp_884;
    precise float temp_885;
    precise float temp_886;
    precise float temp_887;
    precise float temp_888;
    precise float temp_889;
    precise float temp_890;
    precise float temp_891;
    precise float temp_892;
    precise float temp_893;
    precise float temp_894;
    precise float temp_895;
    precise float temp_896;
    precise float temp_897;
    precise float temp_898;
    precise float temp_899;
    precise float temp_900;
    precise float temp_901;
    precise float temp_902;
    int temp_903;
    precise float temp_904;
    precise float temp_905;
    precise float temp_906;
    precise float temp_907;
    precise float temp_908;
    int temp_909;
    int temp_910;
    precise float temp_911;
    precise float temp_912;
    bool temp_913;
    precise float temp_914;
    precise float temp_915;
    precise float temp_916;
    precise float temp_917;
    precise float temp_918;
    int temp_919;
    precise float temp_920;
    precise float temp_921;
    int temp_922;
    int temp_923;
    int temp_924;
    int temp_925;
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
    int temp_945;
    int temp_946;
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
    precise float temp_957;
    precise float temp_958;
    precise float temp_959;
    precise float temp_960;
    precise float temp_961;
    precise float temp_962;
    precise float temp_963;
    precise float temp_964;
    precise float temp_965;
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
    bool temp_979;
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
    precise float temp_990;
    bool temp_991;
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
    int temp_1009;
    int temp_1010;
    precise float temp_1011;
    bool temp_1012;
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
    uint temp_1062;
    precise float temp_1063;
    bool temp_1064;
    bool temp_1065;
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
    precise float temp_1110;
    precise float temp_1111;
    precise float temp_1112;
    precise float temp_1113;
    precise float temp_1114;
    precise float temp_1115;
    precise float temp_1116;
    precise float temp_1117;
    precise float temp_1118;
    precise float temp_1119;
    int temp_1120;
    precise float temp_1121;
    precise float temp_1122;
    precise float temp_1123;
    int temp_1124;
    int temp_1125;
    int temp_1126;
    precise float temp_1127;
    int temp_1128;
    int temp_1129;
    int temp_1130;
    precise float temp_1131;
    int temp_1132;
    int temp_1133;
    int temp_1134;
    precise float temp_1135;
    int temp_1136;
    precise float temp_1137;
    precise float temp_1138;
    precise float temp_1139;
    precise float temp_1140;
    precise float temp_1141;
    precise float temp_1142;
    int temp_1143;
    int temp_1144;
    int temp_1145;
    int temp_1146;
    precise float temp_1147;
    precise float temp_1148;
    precise float temp_1149;
    precise float temp_1150;
    precise float temp_1151;
    precise float temp_1152;
    precise float temp_1153;
    precise float temp_1154;
    int temp_1155;
    int temp_1156;
    int temp_1157;
    int temp_1158;
    precise float temp_1159;
    precise float temp_1160;
    precise float temp_1161;
    int temp_1162;
    bool temp_1163;
    precise float temp_1164;
    precise float temp_1165;
    precise float temp_1166;
    precise float temp_1167;
    precise float temp_1168;
    precise float temp_1169;
    precise float temp_1170;
    precise float temp_1171;
    precise float temp_1172;
    precise float temp_1173;
    precise float temp_1174;
    precise vec4 temp_1175;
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
    precise vec3 temp_1186;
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
    precise float temp_1199;
    precise float temp_1200;
    precise vec3 temp_1201;
    precise float temp_1202;
    precise float temp_1203;
    precise float temp_1204;
    precise float temp_1205;
    precise float temp_1206;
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
    bool temp_1222;
    precise float temp_1223;
    precise float temp_1224;
    precise float temp_1225;
    precise float temp_1226;
    precise float temp_1227;
    precise float temp_1228;
    precise float temp_1229;
    int temp_1230;
    int temp_1231;
    precise float temp_1232;
    precise float temp_1233;
    precise float temp_1234;
    precise float temp_1235;
    precise float temp_1236;
    precise float temp_1237;
    precise float temp_1238;
    precise float temp_1239;
    precise float temp_1240;
    precise float temp_1241;
    precise float temp_1242;
    precise float temp_1243;
    precise float temp_1244;
    precise float temp_1245;
    precise vec3 temp_1246;
    precise vec3 temp_1247;
    precise vec4 temp_1248;
    precise float temp_1249;
    precise float temp_1250;
    bool temp_1251;
    precise float temp_1252;
    precise float temp_1253;
    precise float temp_1254;
    precise float temp_1255;
    precise float temp_1256;
    precise float temp_1257;
    precise float temp_1258;
    precise float temp_1259;
    precise float temp_1260;
    precise float temp_1261;
    precise float temp_1262;
    precise float temp_1263;
    precise float temp_1264;
    precise float temp_1265;
    precise float temp_1266;
    precise float temp_1267;
    precise float temp_1268;
    temp_1163 = false;
    temp_1065 = false;
    temp_1064 = false;
    temp_784 = false;
    temp_668 = false;
    temp_653 = false;
    temp_674 = false;
    temp_673 = false;
    temp_579 = false;
    temp_578 = false;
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
    temp_37 = clamp(abs(temp_21 + -0.5) * 2.0, 0.0, 1.0);
    temp_38 = fma(fp_c4.data[4].z, fp_c3.data[0].z, fma(fp_c4.data[4].x, fp_c3.data[0].x, fp_c4.data[4].y * fp_c3.data[0].y)) + fp_c3.data[0].w + fma(temp_36, fp_c3.data[0].z, fma(temp_35, fp_c3.data[0].x, temp_34 * fp_c3.data[0].y));
    temp_39 = fma(fp_c4.data[4].z, fp_c3.data[1].z, fma(fp_c4.data[4].x, fp_c3.data[1].x, fp_c4.data[4].y * fp_c3.data[1].y)) + fp_c3.data[1].w + fma(temp_36, fp_c3.data[1].z, fma(temp_35, fp_c3.data[1].x, temp_34 * fp_c3.data[1].y));
    temp_40 = gl_FragCoord.x * fp_c3.data[18].z;
    temp_41 = gl_FragCoord.y * fp_c3.data[18].w;
    temp_42 = fma(fp_c4.data[4].z, fp_c3.data[2].z, fma(fp_c4.data[4].x, fp_c3.data[2].x, fp_c4.data[4].y * fp_c3.data[2].y)) + fp_c3.data[2].w + fma(temp_36, fp_c3.data[2].z, fma(temp_35, fp_c3.data[2].x, temp_34 * fp_c3.data[2].y));
    temp_43 = fma(temp_42, temp_42, fma(temp_38, temp_38, temp_39 * temp_39));
    temp_44 = temp_39 * inversesqrt(temp_43);
    temp_45 = temp_38 * inversesqrt(temp_43);
    temp_46 = temp_42 * inversesqrt(temp_43);
    temp_47 = clamp(abs(temp_18 + -0.5) * 2.0, 0.0, 1.0);
    temp_48 = clamp(fma(clamp(fma(in_attr2.z, temp_46, fma(in_attr2.x, temp_45, in_attr2.y * temp_44)) + 1.0, 0.0, 1.0), 2.50000024, -1.50000024), 0.0, 1.0);
    temp_49 = fma((-(temp_48)), temp_48, 1.0);
    temp_50 = clamp(fma(sqrt(temp_43), 0.00999999978, -0.5), 0.0, 1.0);
    temp_51 = fma(clamp(sqrt(temp_43) * 0.25, 0.0, 1.0), -0.850000024, 0.850000024);
    temp_52 = fma(min(temp_49, fma((-(temp_50)), temp_50, 1.0)), 0.899999976, 0.100000001);
    temp_53 = temp_52 * min(max(fma(temp_49, fma(fma(temp_47, (-(temp_28)) + temp_29.y, temp_28), 2.0, -1.0), fma(fma(temp_37, (-(temp_32)) + temp_33.y, temp_32), 2.0, -1.0)), -1.0), 1.0);
    temp_54 = fma((-(temp_51)), temp_51, 1.0) * fp_c5.data[18].x * (-(1.0 / (temp_42 * fp_c3.data[17].y)));
    temp_55 = temp_52 * min(max(fma(temp_49, fma(fma(temp_47, (-(temp_27)) + temp_29.x, temp_27), 2.0, -1.0), fma(fma(temp_37, (-(temp_31)) + temp_33.x, temp_31), 2.0, -1.0)), -1.0), 1.0);
    temp_56 = temp_35 + fp_c4.data[4].x;
    temp_57 = temp_36 + fp_c4.data[4].z;
    temp_58 = temp_55 * temp_54;
    temp_59 = temp_53 * temp_54;
    temp_60 = texture(fp_t_tcb_10, vec2(temp_40, temp_41)).xyzw;
    temp_61 = temp_60.x;
    temp_62 = texture(fp_t_tcb_12, vec2(fma(temp_56, fp_c6.data[41].z, (-(fp_c6.data[41].x))), fma(temp_57, fp_c6.data[41].w, (-(fp_c6.data[41].y))))).yz;
    temp_63 = temp_62.y;
    temp_64 = textureGather(fp_t_tcb_30, vec2(temp_40 + temp_58, temp_41 + temp_59), 0).xyzw;
    temp_65 = temp_34 + fp_c4.data[4].y;
    temp_66 = in_attr5.x;
    temp_67 = in_attr5.y;
    temp_68 = in_attr5.z;
    temp_69 = clamp(((-(temp_65 + -0.200000003)) + fp_c3.data[12].w) * 2.5, 0.0, 1.0);
    temp_70 = fma(fma(temp_69, -2.0, 3.0) * (temp_69 * temp_69), 0.399999976, 0.600000024);
    temp_71 = (-(temp_65)) + (temp_60.z + fp_c3.data[12].w);
    temp_72 = temp_63 * temp_70;
    temp_73 = temp_62.x * temp_70;
    temp_74 = min((-(temp_42)), temp_60.y) > max(temp_61, fp_c3.data[14].x) ? temp_71 : 0.0;
    temp_75 = fma(temp_73, temp_73, temp_72 * temp_72);
    temp_76 = temp_74 > 0.0;
    temp_77 = sqrt(clamp((-(temp_75)) + 1.0, 0.0, 1.0));
    temp_78 = temp_71;
    temp_79 = temp_63;
    temp_80 = temp_75;
    if (!temp_76)
    {
        temp_78 = fp_c6.data[5].x;
        temp_79 = fp_c6.data[5].z;
        temp_80 = fp_c6.data[5].y;
    }
    temp_81 = temp_78;
    temp_82 = temp_79;
    temp_83 = temp_80;
    temp_84 = temp_81;
    temp_85 = temp_83;
    temp_86 = temp_82;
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
    temp_92 = fma(temp_55, 1.00393701, -0.003937006);
    temp_93 = fma(temp_53, 1.00393701, -0.003937006);
    temp_94 = fma(temp_72, fp_c3.data[0].z, fma(temp_73, fp_c3.data[0].x, temp_77 * fp_c3.data[0].y));
    temp_95 = fma(temp_72, fp_c3.data[2].z, fma(temp_73, fp_c3.data[2].x, temp_77 * fp_c3.data[2].y));
    temp_96 = fma(temp_72, fp_c3.data[1].z, fma(temp_73, fp_c3.data[1].x, temp_77 * fp_c3.data[1].y));
    temp_97 = sqrt(clamp((-(fma(temp_92, temp_92, temp_93 * temp_93))) + 1.0, 0.0, 1.0));
    temp_98 = in_attr4.x * temp_93;
    temp_99 = fma(temp_96, temp_97, fma(temp_67, temp_92, temp_98 * fma(temp_66, temp_95, (-(temp_68 * temp_94)))));
    temp_100 = fma(temp_94, temp_97, fma(temp_66, temp_92, temp_98 * fma(temp_68, temp_96, (-(temp_67 * temp_95)))));
    temp_101 = fma(temp_95, temp_97, fma(temp_68, temp_92, temp_98 * fma(temp_67, temp_94, (-(temp_66 * temp_96)))));
    temp_102 = inversesqrt(fma(temp_101, temp_101, fma(temp_100, temp_100, temp_99 * temp_99)));
    temp_103 = temp_99 * temp_102;
    temp_104 = temp_100 * temp_102;
    temp_105 = temp_101 * temp_102;
    temp_106 = fma(temp_46, temp_105, fma(temp_45, temp_104, temp_44 * temp_103));
    temp_107 = temp_106 + temp_106;
    temp_108 = fma(temp_103, (-(temp_107)), temp_44);
    temp_109 = fma(temp_104, (-(temp_107)), temp_45);
    temp_110 = fma(temp_105, (-(temp_107)), temp_46);
    temp_111 = fma(temp_110, fp_c3.data[11].z, fma(temp_109, fp_c3.data[11].x, temp_108 * fp_c3.data[11].y));
    temp_112 = fma(temp_109, fp_c3.data[13].x, temp_108 * fp_c3.data[13].y);
    temp_113 = temp_111 != 0.0;
    temp_114 = fma(temp_110, fp_c3.data[13].z, temp_112);
    temp_115 = temp_114 > 0.0 || temp_113;
    temp_116 = floatBitsToInt(temp_112);
    temp_117 = floatBitsToInt(temp_101);
    temp_118 = temp_115;
    if (!temp_113)
    {
        temp_119 = !(temp_114 < 0.0) ? 0 : 1;
        temp_116 = temp_119;
        temp_117 = ~temp_119 + 1 + 1;
    }
    temp_120 = temp_116;
    temp_121 = temp_117;
    temp_122 = temp_121;
    temp_123 = intBitsToFloat(temp_120);
    if (!temp_115)
    {
        temp_122 = ~temp_120 + 1;
    }
    temp_124 = temp_122;
    if (!temp_113)
    {
        temp_123 = float(temp_124) * 1.57079637;
    }
    temp_125 = temp_123;
    temp_126 = temp_125;
    if (!(!temp_113))
    {
        temp_127 = min(abs(temp_111), abs(temp_114)) * (1.0 / max(abs(temp_111), abs(temp_114)));
        temp_128 = temp_127 * temp_127;
        temp_129 = fma(temp_127, temp_128 * fma(temp_128, fma(temp_128, -0.0464964733, 0.159314215), -0.327622771), temp_127);
        temp_130 = temp_129;
        if (abs(temp_114) > abs(temp_111))
        {
            temp_130 = (-(temp_129)) + 1.57079637;
        }
        temp_131 = temp_130;
        temp_132 = temp_131;
        if (!(!(temp_111 < 0.0)))
        {
            temp_132 = (-(temp_131)) + 3.14159274;
        }
        temp_133 = temp_132;
        temp_126 = !(!(temp_114 < 0.0)) ? (-(temp_133)) : temp_133;
    }
    temp_134 = temp_126;
    temp_135 = fma(temp_134, 0.159154937, 1.0);
    temp_136 = fma(temp_95, temp_105, fma(temp_94, temp_104, temp_96 * temp_103));
    temp_137 = fma((-(temp_104)), temp_136, temp_94) * 0.300000012;
    temp_138 = temp_135 + (-(floor(temp_135)));
    temp_139 = clamp((temp_42 + fma(min(min(temp_64.x, temp_64.y), min(temp_64.z, temp_64.w)), fp_c3.data[16].x, fp_c3.data[14].x)) * fp_c5.data[18].y, 0.0, 1.0);
    temp_140 = fma((-(temp_105)), temp_136, temp_95) * 0.300000012;
    temp_142 = Shuffle(floatBitsToInt(temp_138), 0, 0x1C03, temp_141);
    temp_143 = fma(temp_134, 0.159154937, 0.5);
    temp_145 = Shuffle(floatBitsToInt(temp_143), 0, 0x1C03, temp_144);
    temp_146 = Helper_SwizzleAdd(intBitsToFloat(temp_142), temp_138, 235);
    temp_147 = fma((-(temp_103)), temp_136, temp_96) * 0.300000012;
    temp_148 = fma(fma(temp_58, temp_139, temp_40), 0.5, 0.5);
    temp_149 = Helper_SwizzleAdd(intBitsToFloat(temp_145), temp_143, 235);
    temp_151 = Shuffle(floatBitsToInt(temp_146), 1, 0x1C03, temp_150);
    temp_153 = Shuffle(floatBitsToInt(temp_149), 1, 0x1C03, temp_152);
    temp_154 = temp_65 + fma(temp_140, fp_c3.data[12].z, fma(temp_137, fp_c3.data[12].x, temp_147 * fp_c3.data[12].y));
    temp_155 = temp_56 + fma(temp_140, fp_c3.data[11].z, fma(temp_137, fp_c3.data[11].x, temp_147 * fp_c3.data[11].y));
    temp_156 = temp_57 + fma(temp_140, fp_c3.data[13].z, fma(temp_137, fp_c3.data[13].x, temp_147 * fp_c3.data[13].y));
    temp_158 = Shuffle(floatBitsToInt(temp_149), 2, 0x1C03, temp_157);
    temp_160 = Shuffle(floatBitsToInt(temp_146), 2, 0x1C03, temp_159);
    temp_161 = fma(fma(temp_59, temp_139, temp_41), 0.5, 0.5);
    temp_162 = fma(temp_110, fp_c3.data[12].z, fma(temp_109, fp_c3.data[12].x, temp_108 * fp_c3.data[12].y));
    temp_163 = 1.0 / (fma(temp_156, fp_c3.data[0x31A].z, fma(temp_155, fp_c3.data[0x31A].x, temp_154 * fp_c3.data[0x31A].y)) + fp_c3.data[0x31A].w);
    temp_164 = textureGather(fp_t_tcb_30, vec2(fma(0.25, fp_c3.data[18].z, temp_40), fma(0.25, fp_c3.data[18].w, temp_41)), 0).xzw;
    temp_165 = texture(fp_t_tcb_C, vec2(!(!(abs(intBitsToFloat(temp_153)) + abs(intBitsToFloat(temp_158)) + -9.99999975E-05 < abs(intBitsToFloat(temp_151)) + abs(intBitsToFloat(temp_160)))) ? temp_143 : 0.0, fma(temp_162, 0.5, 0.5))).x;
    temp_166 = texture(fp_t_tcb_2C, vec2((fma(temp_156, fp_c3.data[0x317].z, fma(temp_155, fp_c3.data[0x317].x, temp_154 * fp_c3.data[0x317].y)) + fp_c3.data[0x317].w) * temp_163, (fma(temp_156, fp_c3.data[0x318].z, fma(temp_155, fp_c3.data[0x318].x, temp_154 * fp_c3.data[0x318].y)) + fp_c3.data[0x318].w) * temp_163)).x;
    temp_167 = texture(fp_t_tcb_2E, vec2(abs(temp_148 + (-(floor(temp_148))) + -0.5) * 2.0, abs(temp_161 + (-(floor(temp_161))) + -0.5) * 2.0)).xyz;
    temp_168 = temp_167.x;
    temp_169 = fma(fp_c3.data[7].z, 0.5, temp_40 + -0.5);
    temp_170 = fp_c3.data[17].x * -2.0;
    temp_171 = fma(fp_c3.data[8].z, -0.5, temp_41 + -0.5);
    temp_172 = fp_c3.data[17].y * 2.0;
    temp_173 = temp_170 * temp_169;
    temp_174 = temp_172 * temp_171;
    temp_175 = temp_39 + temp_147;
    temp_176 = temp_38 + temp_137;
    temp_177 = temp_42 + temp_140;
    temp_178 = fma(temp_164.z, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_179 = fma(temp_164.y, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_180 = fma(temp_164.x, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_181 = in_attr12.x;
    temp_182 = temp_173 * (-(temp_178));
    temp_183 = temp_174 * (-(temp_178));
    temp_184 = temp_178 + (-(temp_179));
    temp_185 = temp_178 + (-(temp_180));
    temp_186 = fma(temp_173, (-(temp_180)), (-(temp_182)));
    temp_187 = fma(temp_170 * (temp_169 + fp_c3.data[18].z), (-(temp_179)), (-(temp_182)));
    temp_188 = fma(temp_174, (-(temp_179)), (-(temp_183)));
    temp_189 = fma(temp_172 * (temp_171 + fp_c3.data[18].w), (-(temp_180)), (-(temp_183)));
    temp_190 = fma(temp_187, temp_185, (-(temp_184 * temp_186)));
    temp_191 = fma(temp_184, temp_189, (-(temp_188 * temp_185)));
    temp_192 = fma(temp_188, temp_186, (-(temp_187 * temp_189)));
    temp_193 = inversesqrt(fma(temp_192, temp_192, fma(temp_191, temp_191, temp_190 * temp_190)));
    temp_194 = temp_190 * temp_193;
    temp_195 = temp_191 * temp_193;
    temp_196 = temp_192 * temp_193;
    temp_197 = fma(temp_105, fp_c3.data[11].z, fma(temp_104, fp_c3.data[11].x, temp_103 * fp_c3.data[11].y));
    temp_198 = fma(temp_105, fp_c3.data[12].z, fma(temp_104, fp_c3.data[12].x, temp_103 * fp_c3.data[12].y));
    temp_199 = fma(temp_196, fp_c3.data[11].z, fma(temp_195, fp_c3.data[11].x, temp_194 * fp_c3.data[11].y)) + (-(temp_197));
    temp_200 = fma(temp_196, fp_c3.data[12].z, fma(temp_195, fp_c3.data[12].x, temp_194 * fp_c3.data[12].y)) + (-(temp_198));
    temp_201 = fma(temp_105, fp_c3.data[13].z, fma(temp_104, fp_c3.data[13].x, temp_103 * fp_c3.data[13].y));
    temp_202 = fma(temp_199, fp_c6.data[67].w, temp_197);
    temp_203 = fma(temp_196, fp_c3.data[13].z, fma(temp_195, fp_c3.data[13].x, temp_194 * fp_c3.data[13].y)) + (-(temp_201));
    temp_204 = fma(temp_200, fp_c6.data[67].w, temp_198);
    temp_205 = fma(temp_203, fp_c6.data[67].w, temp_201);
    temp_206 = fma(clamp((clamp(0.0 + temp_106, 0.0, 1.0) + (-(fp_c5.data[14].y))) * (1.0 / (fp_c5.data[14].x + (-(fp_c5.data[14].y)))), 0.0, 1.0), fp_c5.data[18].z + -1.0, 1.0);
    temp_207 = temp_167.y * fp_c5.data[8].y;
    temp_208 = fma((-(temp_42)), fp_c6.data[66].z, 1.0) * fma(exp2(log2(abs(clamp(fma((-(fma(temp_203, fp_c6.data[112].w, temp_201))), fp_c6.data[23].z, fma((-(fma(temp_200, fp_c6.data[112].w, temp_198))), fp_c6.data[23].y, (-(fma(temp_199, fp_c6.data[112].w, temp_197) * fp_c6.data[23].x)))), 0.0, 1.0))) * fp_c6.data[112].z), (-(fp_c6.data[112].x)) + fp_c6.data[112].y, fp_c6.data[112].x);
    temp_209 = fma(fma(temp_194 + (-(temp_103)), fp_c6.data[112].w, temp_103), temp_208, temp_39);
    temp_210 = fma(exp2(log2(abs(clamp(fma((-(temp_205)), fp_c6.data[23].z, fma((-(temp_204)), fp_c6.data[23].y, (-(temp_202 * fp_c6.data[23].x)))), 0.0, 1.0))) * fp_c6.data[67].z), (-(fp_c6.data[67].x)) + fp_c6.data[67].y, fp_c6.data[67].x);
    temp_211 = fma(fma(temp_195 + (-(temp_104)), fp_c6.data[112].w, temp_104), temp_208, temp_38);
    temp_212 = fma(fma(temp_196 + (-(temp_105)), fp_c6.data[112].w, temp_105), temp_208, temp_42);
    temp_213 = fma(temp_202, temp_210, temp_56);
    temp_214 = fma(temp_204, temp_210, temp_65);
    temp_215 = fma(temp_205, temp_210, temp_57);
    temp_216 = fma(temp_211, fp_c3.data[0x30B].x, temp_209 * fp_c3.data[0x30B].y);
    temp_217 = max(0.0, clamp(fma(temp_156, fp_c3.data[0x319].z, fma(temp_155, fp_c3.data[0x319].x, temp_154 * fp_c3.data[0x319].y)) + fp_c3.data[0x319].w, 0.0, 1.0) > temp_166 ? 1.0 : 0.0);
    temp_218 = fma(temp_212, fp_c3.data[0x304].z, fma(temp_211, fp_c3.data[0x304].x, temp_209 * fp_c3.data[0x304].y));
    temp_219 = temp_217 < 1.0 && 0.0 != fp_c6.data[64].z;
    temp_220 = fma(temp_212, fp_c3.data[0x306].z, fma(temp_211, fp_c3.data[0x306].x, temp_209 * fp_c3.data[0x306].y));
    temp_221 = fma(temp_212, fp_c3.data[0x308].z, fma(temp_211, fp_c3.data[0x308].x, temp_209 * fp_c3.data[0x308].y));
    temp_222 = fma(temp_212, fp_c3.data[0x309].z, fma(temp_211, fp_c3.data[0x309].x, temp_209 * fp_c3.data[0x309].y));
    temp_223 = fma(temp_212, fp_c3.data[0x30B].z, temp_216);
    temp_224 = fma(temp_212, fp_c3.data[0x30D].z, fma(temp_211, fp_c3.data[0x30D].x, temp_209 * fp_c3.data[0x30D].y));
    temp_225 = fma(temp_212, fp_c3.data[0x30E].z, fma(temp_211, fp_c3.data[0x30E].x, temp_209 * fp_c3.data[0x30E].y));
    temp_226 = fma(temp_212, fp_c3.data[0x30F].z, fma(temp_211, fp_c3.data[0x30F].x, temp_209 * fp_c3.data[0x30F].y));
    temp_227 = temp_181 * (temp_165 * temp_165) * fp_c5.data[12].x;
    temp_228 = fma(temp_45, fp_c3.data[13].x, temp_44 * fp_c3.data[13].y);
    temp_229 = temp_167.z * fp_c5.data[8].z;
    temp_230 = fma(temp_46, fp_c3.data[11].z, fma(temp_45, fp_c3.data[11].x, temp_44 * fp_c3.data[11].y));
    temp_231 = fma(temp_46, fp_c3.data[12].z, fma(temp_45, fp_c3.data[12].x, temp_44 * fp_c3.data[12].y));
    temp_232 = fma(temp_46, fp_c3.data[13].z, temp_228);
    temp_233 = temp_181 * fma(clamp(fma(temp_162, -50.0, 0.5), 0.0, 1.0), 0.949999988, 0.0500000007) * fp_c5.data[18].w;
    temp_234 = temp_168;
    temp_235 = temp_229;
    temp_236 = temp_224;
    temp_237 = temp_225;
    temp_238 = floatBitsToInt(temp_222);
    temp_239 = floatBitsToInt(temp_228);
    temp_240 = floatBitsToInt(temp_226);
    temp_241 = floatBitsToInt(temp_220);
    temp_242 = floatBitsToInt(temp_218);
    temp_243 = floatBitsToInt(temp_206);
    temp_244 = floatBitsToInt(temp_223);
    temp_245 = floatBitsToInt(temp_216);
    temp_246 = temp_207;
    temp_247 = floatBitsToInt(temp_221);
    if (!temp_219)
    {
        temp_234 = 0.0;
    }
    temp_248 = temp_234;
    temp_249 = temp_248;
    if (!(!temp_219))
    {
        temp_250 = (-(temp_42)) > fp_c3.data[0x315].y;
        temp_251 = fma(temp_212, fp_c3.data[0x307].z, fma(temp_211, fp_c3.data[0x307].x, temp_209 * fp_c3.data[0x307].y)) + fp_c3.data[0x307].w;
        temp_252 = temp_223 + fp_c3.data[0x30B].w;
        temp_253 = temp_226 + fp_c3.data[0x30F].w;
        temp_254 = temp_218 + fp_c3.data[0x304].w;
        temp_255 = fma(temp_212, fp_c3.data[0x305].z, fma(temp_211, fp_c3.data[0x305].x, temp_209 * fp_c3.data[0x305].y)) + fp_c3.data[0x305].w;
        temp_256 = temp_220 + fp_c3.data[0x306].w;
        temp_257 = temp_221 + fp_c3.data[0x308].w;
        temp_258 = temp_222 + fp_c3.data[0x309].w;
        temp_259 = 2;
        temp_260 = temp_251;
        temp_261 = temp_254;
        temp_262 = temp_255;
        temp_263 = temp_256;
        temp_264 = floatBitsToInt(temp_256);
        temp_265 = floatBitsToInt(temp_254);
        temp_238 = floatBitsToInt(temp_258);
        temp_240 = floatBitsToInt(temp_253);
        temp_244 = floatBitsToInt(temp_252);
        temp_247 = floatBitsToInt(temp_257);
        if (!temp_250)
        {
            temp_259 = 1;
        }
        temp_266 = temp_259;
        temp_267 = fma(temp_212, fp_c3.data[0x30A].z, fma(temp_211, fp_c3.data[0x30A].x, temp_209 * fp_c3.data[0x30A].y)) + fp_c3.data[0x30A].w;
        temp_268 = temp_266;
        if (!((-(temp_42)) > fp_c3.data[0x315].x))
        {
            temp_268 = !temp_250 ? 0 : 1;
        }
        temp_269 = temp_268;
        temp_270 = fma(temp_212, fp_c3.data[0x30C].z, fma(temp_211, fp_c3.data[0x30C].x, temp_209 * fp_c3.data[0x30C].y)) + fp_c3.data[0x30C].w;
        temp_271 = temp_224 + fp_c3.data[0x30D].w;
        temp_272 = temp_225 + fp_c3.data[0x30E].w;
        temp_273 = temp_269 + 1;
        temp_274 = intBitsToFloat(temp_269);
        temp_239 = floatBitsToInt(temp_272);
        if (!((-(temp_42)) > fp_c3.data[0x315].z))
        {
            temp_273 = temp_269;
        }
        temp_275 = temp_273;
        temp_276 = min(temp_275, 2) << 4;
        temp_277 = temp_276 == 0;
        temp_278 = temp_276 == 16;
        temp_279 = temp_276 == 32;
        temp_280 = intBitsToFloat(temp_275);
        temp_281 = temp_279;
        if (temp_277)
        {
            temp_235 = temp_251;
        }
        temp_282 = temp_235;
        temp_283 = temp_282;
        if (temp_278)
        {
            temp_283 = temp_252;
        }
        temp_284 = temp_283;
        temp_285 = temp_284;
        if (temp_279)
        {
            temp_285 = temp_253;
        }
        temp_286 = temp_285;
        temp_287 = floatBitsToInt(temp_286);
        if (temp_277)
        {
            temp_274 = temp_254;
        }
        temp_288 = temp_274;
        temp_289 = 1.0 / temp_286;
        temp_290 = temp_288;
        if (temp_277)
        {
            temp_236 = temp_255;
            temp_237 = temp_256;
        }
        temp_291 = temp_236;
        temp_292 = temp_237;
        temp_293 = temp_291;
        temp_294 = temp_292;
        if (temp_278)
        {
            temp_290 = temp_257;
            temp_293 = temp_258;
            temp_294 = temp_267;
        }
        temp_295 = temp_290;
        temp_296 = temp_293;
        temp_297 = temp_294;
        temp_298 = temp_295;
        temp_299 = temp_296;
        temp_300 = temp_297;
        if (temp_279)
        {
            temp_298 = temp_270;
            temp_299 = temp_271;
            temp_300 = temp_272;
        }
        temp_301 = temp_298;
        temp_302 = temp_299;
        temp_303 = temp_300;
        temp_304 = temp_289 * temp_301;
        temp_305 = texture(fp_t_tcb_22, vec4(temp_304, temp_289 * temp_302, float(int(clamp(uint(max(roundEven(float(temp_275)), 0.0)), 0u, 0xFFFFu))), clamp(temp_289 * temp_303, 0.0, 1.0)));
        temp_306 = temp_275 != 0;
        temp_307 = temp_289;
        temp_308 = temp_304;
        temp_309 = temp_304;
        if (!temp_306)
        {
            temp_287 = -1;
            temp_307 = 0.0;
        }
        temp_310 = temp_287;
        temp_311 = temp_307;
        temp_312 = temp_310;
        temp_313 = temp_311;
        if (!(!temp_306))
        {
            temp_314 = temp_275 + -1;
            temp_315 = temp_314 << 2;
            temp_316 = temp_315 == 0;
            temp_317 = temp_315 == 4;
            temp_318 = temp_315 == 8;
            temp_319 = temp_315 == 12;
            temp_320 = intBitsToFloat(temp_315);
            temp_280 = intBitsToFloat(temp_314);
            temp_281 = temp_318;
            if (temp_316)
            {
                temp_308 = fp_c6.data[65].x;
            }
            temp_321 = temp_308;
            temp_322 = temp_321;
            if (temp_317)
            {
                temp_322 = fp_c6.data[65].y;
            }
            temp_323 = temp_322;
            temp_324 = temp_323;
            if (temp_318)
            {
                temp_324 = fp_c6.data[65].z;
            }
            temp_325 = temp_324;
            temp_326 = temp_325;
            if (temp_319)
            {
                temp_326 = fp_c6.data[65].w;
            }
            temp_327 = temp_326;
            temp_309 = temp_327;
            if (temp_316)
            {
                temp_320 = fp_c3.data[0x315].x;
            }
            temp_328 = temp_320;
            temp_329 = temp_328;
            if (temp_317)
            {
                temp_329 = fp_c3.data[0x315].y;
            }
            temp_330 = temp_329;
            temp_331 = temp_330;
            if (temp_318)
            {
                temp_331 = fp_c3.data[0x315].z;
            }
            temp_332 = temp_331;
            temp_333 = temp_332;
            if (temp_319)
            {
                temp_333 = fp_c3.data[0x315].w;
            }
            temp_334 = temp_333;
            temp_335 = (-(temp_42)) + (-(temp_334));
            temp_312 = !(!(temp_335 < temp_327)) ? temp_314 : -1;
            temp_313 = clamp(temp_335 * (1.0 / temp_327), 0.0, 1.0);
        }
        temp_336 = temp_312;
        temp_337 = temp_313;
        temp_338 = temp_280;
        temp_339 = temp_281;
        temp_340 = temp_309;
        temp_341 = temp_336 != -1;
        temp_342 = clamp(fma((-(temp_42)), fp_c6.data[66].x, (-(fp_c6.data[66].y))), 0.0, 1.0);
        temp_343 = temp_338;
        temp_344 = temp_339;
        temp_345 = temp_340;
        temp_245 = floatBitsToInt(temp_342);
        if (!temp_341)
        {
            temp_343 = temp_305;
        }
        temp_346 = temp_343;
        temp_347 = temp_346;
        if (!(!temp_341))
        {
            temp_348 = min(temp_336, 2) << 4;
            temp_349 = temp_348 == 16;
            temp_350 = temp_348 == 32;
            temp_344 = temp_350;
            if (temp_349)
            {
                temp_260 = temp_252;
            }
            temp_351 = temp_260;
            temp_352 = temp_351;
            if (temp_350)
            {
                temp_352 = temp_253;
            }
            temp_353 = temp_352;
            if (temp_349)
            {
                temp_261 = temp_257;
            }
            temp_354 = temp_261;
            temp_355 = temp_354;
            if (temp_350)
            {
                temp_355 = temp_270;
            }
            temp_356 = temp_355;
            temp_357 = 1.0 / temp_353;
            temp_265 = floatBitsToInt(temp_356);
            if (temp_349)
            {
                temp_262 = temp_258;
                temp_263 = temp_267;
            }
            temp_358 = temp_262;
            temp_359 = temp_263;
            temp_360 = temp_358;
            temp_361 = temp_359;
            if (temp_350)
            {
                temp_360 = temp_271;
                temp_361 = temp_272;
            }
            temp_362 = temp_360;
            temp_363 = temp_361;
            temp_364 = texture(fp_t_tcb_22, vec4(temp_357 * temp_356, temp_357 * temp_362, float(int(clamp(uint(max(roundEven(float(temp_336)), 0.0)), 0u, 0xFFFFu))), clamp(temp_357 * temp_363, 0.0, 1.0)));
            temp_347 = fma((-(temp_305)) + temp_364, temp_337, temp_305);
            temp_264 = floatBitsToInt(temp_363);
            temp_345 = temp_364;
        }
        temp_365 = temp_347;
        temp_366 = temp_264;
        temp_367 = temp_265;
        temp_368 = temp_344;
        temp_369 = temp_345;
        temp_249 = max(0.0, (-(fma(temp_342, (-(temp_365)) + 1.0, temp_365))) + 1.0);
        temp_241 = temp_366;
        temp_242 = temp_367;
        temp_243 = floatBitsToInt(temp_365);
        temp_118 = temp_368;
        temp_246 = temp_369;
    }
    temp_370 = temp_249;
    temp_371 = temp_238;
    temp_372 = temp_239;
    temp_373 = temp_240;
    temp_374 = temp_241;
    temp_375 = temp_242;
    temp_376 = temp_243;
    temp_377 = temp_244;
    temp_378 = temp_118;
    temp_379 = temp_245;
    temp_380 = temp_246;
    temp_381 = temp_247;
    temp_382 = 0.0 != fp_c6.data[64].w;
    temp_383 = temp_380;
    temp_384 = temp_371;
    temp_385 = temp_372;
    temp_386 = temp_373;
    temp_387 = temp_374;
    temp_388 = temp_375;
    temp_389 = temp_376;
    temp_390 = temp_377;
    temp_391 = temp_378;
    temp_392 = temp_379;
    temp_393 = temp_381;
    temp_394 = temp_370;
    temp_395 = temp_374;
    temp_396 = temp_375;
    temp_397 = temp_376;
    temp_398 = temp_377;
    temp_399 = temp_370;
    temp_400 = temp_374;
    temp_401 = temp_375;
    temp_402 = temp_376;
    temp_403 = temp_377;
    if (!temp_382)
    {
        temp_383 = 1.0;
    }
    temp_404 = temp_383;
    temp_405 = temp_404;
    if (!(!temp_382))
    {
        temp_406 = (min(max(0, int(trunc(log2(max(temp_42 * fp_c3.data[151].x, 1.0)) * 0.693147182 * fp_c3.data[150].w))), -2 + floatBitsToInt(fp_c3.data[149].z) + 1) * floatBitsToInt(fp_c3.data[148].y) + min(max(0, int(trunc(temp_41 * float(floatBitsToInt(fp_c3.data[148].x))))), -2 + floatBitsToInt(fp_c3.data[148].x) + 1) * floatBitsToInt(fp_c3.data[149].y) + min(max(0, int(trunc(temp_40 * float(floatBitsToInt(fp_c3.data[149].y))))), -2 + floatBitsToInt(fp_c3.data[149].y) + 1)) * floatBitsToInt(fp_c3.data[148].w) + floatBitsToInt(fp_c3.data[148].z) << 2;
        temp_406 = floatBitsToInt(readInvocationARB(intBitsToFloat(temp_406), gl_SubGroupInvocationARB & 0xFFFFFFFCu));
        temp_407 = uintBitsToFloat(fp_s0.data[int(uint(temp_406 + 8) >> 2)]);
        temp_408 = floatBitsToInt(temp_407) > 0;
        temp_409 = intBitsToFloat(temp_406);
        if (!temp_408)
        {
            temp_409 = 1.0;
        }
        temp_410 = temp_409;
        temp_411 = temp_410;
        if (!(!temp_408))
        {
            temp_412 = 0;
            temp_413 = undef;
            temp_414 = undef;
            temp_415 = undef;
            temp_416 = undef;
            temp_417 = 0.0;
            temp_418 = undef;
            temp_419 = undef;
            temp_420 = 0.0;
            temp_421 = temp_370;
            temp_422 = 1.0;
            do
            {
                temp_423 = temp_412;
                temp_424 = temp_384;
                temp_425 = temp_385;
                temp_426 = temp_386;
                temp_427 = temp_387;
                temp_428 = temp_388;
                temp_429 = temp_389;
                temp_430 = temp_390;
                temp_431 = temp_391;
                temp_432 = temp_392;
                temp_433 = temp_413;
                temp_434 = temp_414;
                temp_435 = temp_415;
                temp_436 = temp_416;
                temp_437 = temp_417;
                temp_438 = temp_418;
                temp_439 = temp_419;
                temp_440 = temp_420;
                temp_441 = floatBitsToInt(temp_421);
                temp_442 = temp_422;
                temp_443 = temp_393;
                temp_444 = uintBitsToFloat(fp_s0.data[int(uint(int(fp_s0.data[int(uint(temp_406 + 12) >> 2)]) + floatBitsToInt(fp_c3.data[149].x) + temp_423 << 2) >> 2)]);
                temp_445 = floatBitsToInt(temp_444) * 96;
                temp_446 = temp_445 + 96;
                temp_447 = uintBitsToFloat(fp_s1.data[int(uint(temp_446) >> 2)]);
                temp_448 = uintBitsToFloat(fp_s1.data[int(uint(temp_446 + 8) >> 2)]);
                temp_449 = uintBitsToFloat(fp_s1.data[int(uint(temp_446 + 12) >> 2)]);
                temp_450 = temp_423 + 1;
                temp_451 = temp_445 + 80;
                temp_412 = temp_450;
                temp_452 = temp_431;
                temp_453 = temp_434;
                temp_454 = temp_435;
                temp_455 = temp_436;
                temp_456 = temp_437;
                temp_457 = temp_438;
                temp_458 = temp_439;
                temp_459 = temp_432;
                temp_460 = temp_433;
                temp_461 = temp_434;
                temp_462 = temp_435;
                temp_463 = temp_436;
                temp_464 = temp_437;
                temp_465 = temp_438;
                temp_466 = temp_439;
                temp_467 = temp_440;
                temp_468 = intBitsToFloat(temp_441);
                temp_469 = temp_442;
                temp_470 = temp_424;
                temp_471 = temp_425;
                temp_472 = temp_426;
                temp_473 = temp_427;
                temp_474 = temp_428;
                temp_475 = temp_429;
                temp_476 = temp_430;
                temp_477 = temp_431;
                temp_478 = temp_432;
                temp_479 = temp_433;
                temp_480 = temp_434;
                temp_481 = temp_435;
                temp_482 = temp_436;
                temp_483 = temp_437;
                temp_484 = temp_438;
                temp_485 = temp_439;
                temp_486 = temp_440;
                temp_487 = temp_441;
                temp_488 = temp_442;
                temp_489 = temp_443;
                if (!(int(fp_s1.data[int(uint(temp_445 + 16) >> 2)]) != 202 || !((floatBitsToInt(temp_447) | int(fp_s1.data[int(uint(temp_446 + 4) >> 2)])) != 0)))
                {
                    temp_490 = floatBitsToInt(temp_444) * 96 + 32;
                    temp_491 = temp_490 + 32;
                    temp_492 = uintBitsToFloat(fp_s1.data[int(uint(temp_491 + 12) >> 2)]);
                    temp_493 = temp_490 + 16;
                    temp_494 = uintBitsToFloat(fp_s1.data[int(uint(temp_490) >> 2)]);
                    temp_495 = uintBitsToFloat(fp_s1.data[int(uint(temp_490 + 4) >> 2)]);
                    temp_496 = uintBitsToFloat(fp_s1.data[int(uint(temp_490 + 8) >> 2)]);
                    temp_497 = uintBitsToFloat(fp_s1.data[int(uint(temp_490 + 12) >> 2)]);
                    temp_498 = temp_492 + fma(temp_215, uintBitsToFloat(fp_s1.data[int(uint(temp_491 + 8) >> 2)]), fma(temp_213, uintBitsToFloat(fp_s1.data[int(uint(temp_491) >> 2)]), temp_214 * uintBitsToFloat(fp_s1.data[int(uint(temp_491 + 4) >> 2)])));
                    temp_499 = fma(temp_213, uintBitsToFloat(fp_s1.data[int(uint(temp_493) >> 2)]), temp_214 * uintBitsToFloat(fp_s1.data[int(uint(temp_493 + 4) >> 2)]));
                    temp_500 = uintBitsToFloat(fp_s1.data[int(uint(temp_493 + 12) >> 2)]) + fma(temp_215, uintBitsToFloat(fp_s1.data[int(uint(temp_493 + 8) >> 2)]), temp_499);
                    temp_501 = temp_497 + fma(temp_215, temp_496, fma(temp_213, temp_494, temp_214 * temp_495));
                    temp_502 = floatBitsToInt(temp_495);
                    temp_503 = floatBitsToInt(temp_496);
                    temp_504 = floatBitsToInt(temp_497);
                    temp_505 = floatBitsToInt(temp_499);
                    temp_506 = floatBitsToInt(temp_501);
                    temp_507 = floatBitsToInt(temp_500);
                    temp_508 = floatBitsToInt(temp_501);
                    temp_509 = floatBitsToInt(temp_500);
                    temp_470 = floatBitsToInt(temp_492);
                    temp_471 = floatBitsToInt(temp_495);
                    temp_472 = floatBitsToInt(temp_496);
                    temp_473 = floatBitsToInt(temp_497);
                    temp_474 = floatBitsToInt(temp_499);
                    temp_475 = floatBitsToInt(temp_501);
                    temp_476 = floatBitsToInt(temp_500);
                    temp_489 = floatBitsToInt(temp_494);
                    if (!(temp_498 >= 1.0))
                    {
                        temp_510 = uintBitsToFloat(fp_s1.data[int(uint(temp_451) >> 2)]);
                        temp_511 = uintBitsToFloat(fp_s1.data[int(uint(temp_451 + 4) >> 2)]);
                        temp_512 = uintBitsToFloat(fp_s1.data[int(uint(temp_451 + 8) >> 2)]);
                        temp_513 = uintBitsToFloat(fp_s1.data[int(uint(temp_451 + 12) >> 2)]);
                        temp_514 = float(bitfieldExtract(floatBitsToUint(temp_510) >> 2, 0, 2));
                        temp_515 = temp_514 != 1.0;
                        temp_516 = floatBitsToInt(temp_514);
                        temp_517 = temp_515;
                        temp_518 = floatBitsToInt(temp_513);
                        if (!temp_515)
                        {
                            temp_452 = false;
                        }
                        temp_519 = temp_452;
                        temp_520 = temp_519;
                        if (!(!temp_515))
                        {
                            temp_521 = temp_514 + -1.0;
                            temp_522 = fma(abs(fma(temp_40, 2.0, -1.0) * fp_c3.data[15].z) * 0.714285731 * (abs(fma(temp_40, 2.0, -1.0) * fp_c3.data[15].z) * 0.714285731), -0.899999976, 0.899999976);
                            temp_523 = temp_521 * ((-(abs(fma(temp_41, 2.0, -1.0) * fp_c6.data[40].y))) + temp_522);
                            temp_502 = floatBitsToInt(temp_523);
                            temp_503 = floatBitsToInt(temp_522);
                            temp_504 = 0x3F800000;
                            temp_505 = 0x3F666666;
                            temp_520 = temp_523 < 0.0;
                            temp_516 = floatBitsToInt(temp_521);
                        }
                        temp_524 = temp_502;
                        temp_525 = temp_503;
                        temp_526 = temp_504;
                        temp_527 = temp_505;
                        temp_528 = temp_520;
                        temp_529 = temp_516;
                        temp_530 = temp_524;
                        temp_531 = temp_525;
                        temp_532 = temp_526;
                        temp_533 = temp_527;
                        temp_534 = temp_528;
                        temp_535 = temp_529;
                        if (temp_528)
                        {
                            temp_517 = false;
                        }
                        temp_536 = temp_517;
                        temp_537 = bitfieldExtract(floatBitsToUint(temp_448), 0, 4);
                        temp_538 = float(bitfieldExtract(floatBitsToUint(temp_448) >> 4, 0, 12));
                        temp_539 = bitfieldExtract(floatBitsToUint(temp_510), 0, 2);
                        temp_540 = float(bitfieldExtract(floatBitsToUint(temp_510) >> 4, 0, 12));
                        temp_541 = temp_536;
                        temp_542 = temp_536;
                        if (!temp_528)
                        {
                            temp_543 = float(bitfieldExtract(floatBitsToUint(temp_512), 8, 8));
                            temp_544 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_513)).y;
                            temp_545 = int(temp_537) != 2;
                            temp_546 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_511)).x;
                            temp_547 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_513)).x + fp_c3.data[12].w;
                            temp_548 = temp_544 + temp_547;
                            temp_549 = (-(temp_546)) + (-0.0 + unpackHalf2x16(floatBitsToUint(temp_511)).y);
                            temp_550 = sqrt(temp_43) + (-(temp_546));
                            temp_551 = float(bitfieldExtract(floatBitsToUint(temp_512), 16, 8));
                            temp_552 = ((-(temp_551)) + float(bitfieldExtract(floatBitsToUint(temp_512), 24, 8))) * 0.00392156886;
                            temp_553 = clamp(fma(temp_543, -0.00392156886, (-(temp_498)) + 1.0) * (1.0 / (((-(temp_543)) + float(bitfieldExtract(floatBitsToUint(temp_512), 0, 8))) * 0.00392156886)), 0.0, 1.0) * 0.00392156886;
                            temp_554 = 1.0 / temp_552;
                            temp_555 = (-(clamp(temp_550 * (1.0 / temp_549), 0.0, 1.0))) + 1.0;
                            temp_556 = (-(clamp(fma(temp_551, -0.00392156886, (-(clamp((temp_65 + (-(temp_548))) * (1.0 / ((-(temp_548)) + ((-(temp_544)) + temp_547))), 0.0, 1.0))) + 1.0) * temp_554, 0.0, 1.0))) + 1.0;
                            temp_557 = clamp(temp_556 * (temp_555 * (float(bitfieldExtract(floatBitsToUint(temp_510), 24, 8)) * temp_553)), 0.0, 1.0);
                            temp_558 = clamp(temp_555 * (float(bitfieldExtract(floatBitsToUint(temp_510), 16, 8)) * temp_553), 0.0, 1.0);
                            temp_559 = temp_557;
                            temp_560 = temp_554;
                            temp_561 = floatBitsToInt(temp_555);
                            temp_562 = floatBitsToInt(temp_543);
                            temp_563 = floatBitsToInt(temp_550);
                            temp_564 = floatBitsToInt(temp_556);
                            temp_565 = floatBitsToInt(temp_549);
                            temp_566 = floatBitsToInt(temp_552);
                            temp_567 = floatBitsToInt(temp_553);
                            temp_568 = temp_545;
                            temp_569 = temp_545;
                            temp_518 = floatBitsToInt(temp_555);
                            temp_530 = floatBitsToInt(temp_543);
                            temp_531 = floatBitsToInt(temp_550);
                            temp_532 = floatBitsToInt(temp_556);
                            temp_533 = floatBitsToInt(temp_549);
                            temp_534 = temp_545;
                            temp_459 = floatBitsToInt(temp_552);
                            temp_460 = floatBitsToInt(temp_558);
                            temp_535 = floatBitsToInt(temp_553);
                            if (!temp_545)
                            {
                                temp_559 = temp_557 * ((-(clamp(sqrt(fma(temp_57 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_449)).y + fp_c3.data[13].w)), temp_57 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_449)).y + fp_c3.data[13].w)), fma(temp_56 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_448)).y + fp_c3.data[11].w)), temp_56 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_448)).y + fp_c3.data[11].w)), (temp_65 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_449)).x + fp_c3.data[12].w))) * (temp_65 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_449)).x + fp_c3.data[12].w)))))) * 3.33333325, 0.0, 1.0))) + 1.0);
                            }
                            temp_570 = temp_559;
                            temp_571 = temp_558 != (-(temp_570));
                            if (!temp_571)
                            {
                                temp_541 = false;
                            }
                            temp_572 = temp_541;
                            temp_542 = temp_572;
                            if (!(!temp_571))
                            {
                                temp_573 = int(temp_539) != 0;
                                if (!temp_573)
                                {
                                    temp_574 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_501, temp_500, temp_498), 0.0);
                                    temp_575 = temp_574;
                                }
                                else
                                {
                                    temp_576 = uint(int(min(uint(int(temp_539) + -1), 3u)) << 2) >> 2;
                                    temp_577 = fp_c1.data[int(temp_576 >> 2)][int(temp_576) & 3];
                                    if (!(floatBitsToInt(temp_577) == 0x3760))
                                    {
                                        temp_578 = floatBitsToInt(temp_577) == 0x38E0;
                                        if (!temp_578)
                                        {
                                            temp_579 = true;
                                        }
                                    }
                                    if (!temp_578)
                                    {
                                        if (!temp_579)
                                        {
                                            temp_580 = fma(temp_540, 3.05250323E-05, temp_500);
                                            temp_581 = fma(temp_540, 3.05250323E-05, temp_501);
                                            temp_582 = fma(temp_540, -3.05250323E-05, temp_501);
                                            temp_583 = fma(temp_540, -3.05250323E-05, temp_500);
                                            temp_584 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_581, temp_580, temp_498), 0.0);
                                            temp_585 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_582, temp_580, temp_498), 0.0);
                                            temp_586 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_581, temp_583, temp_498), 0.0);
                                            temp_587 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_582, temp_583, temp_498), 0.0);
                                            temp_561 = floatBitsToInt(temp_586);
                                            temp_562 = floatBitsToInt(temp_587);
                                            temp_563 = floatBitsToInt(temp_447);
                                            temp_564 = floatBitsToInt(temp_498);
                                            temp_565 = floatBitsToInt(temp_498);
                                            temp_456 = temp_447;
                                            temp_575 = (temp_584 + temp_585 + temp_586 + temp_587) * 0.25;
                                            temp_567 = floatBitsToInt(temp_582);
                                        }
                                    }
                                    if (false || temp_579 || temp_578)
                                    {
                                        if (!temp_579 || temp_578)
                                        {
                                            temp_578 = false;
                                            temp_588 = fma(temp_540, 6.10500647E-05, temp_500);
                                            temp_589 = fma(temp_540, 6.10500647E-05, temp_501);
                                            temp_590 = fma(temp_540, -6.10500647E-05, temp_501);
                                            temp_591 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_589, temp_588, temp_498), 0.0);
                                            temp_592 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_501, temp_588, temp_498), 0.0);
                                            temp_593 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_590, temp_588, temp_498), 0.0);
                                            temp_594 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_589, temp_500, temp_498), 0.0);
                                            temp_595 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_501, temp_500, temp_498), 0.0);
                                            temp_596 = fma(temp_540, -6.10500647E-05, temp_500);
                                            temp_597 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_590, temp_500, temp_498), 0.0);
                                            temp_598 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_589, temp_596, temp_498), 0.0);
                                            temp_599 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_501, temp_596, temp_498), 0.0);
                                            temp_600 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_590, temp_596, temp_498), 0.0);
                                            temp_601 = temp_591 + temp_592 + temp_593 + temp_594;
                                            temp_561 = floatBitsToInt(temp_599);
                                            temp_562 = floatBitsToInt(temp_498);
                                            temp_563 = floatBitsToInt(temp_447);
                                            temp_564 = floatBitsToInt(temp_498);
                                            temp_565 = floatBitsToInt(temp_600);
                                            temp_566 = floatBitsToInt(temp_498);
                                            temp_453 = floatBitsToInt(temp_592);
                                            temp_454 = floatBitsToInt(temp_601);
                                            temp_455 = floatBitsToInt(temp_594);
                                            temp_456 = temp_447;
                                            temp_575 = (temp_595 + temp_601 + temp_597 + temp_598 + temp_599 + temp_600) * 0.111111112;
                                            temp_567 = floatBitsToInt(temp_447);
                                        }
                                        if (false || temp_579)
                                        {
                                            temp_579 = false;
                                            temp_602 = int(temp_539) != 3;
                                            if (temp_602)
                                            {
                                                temp_560 = 0.0;
                                            }
                                            temp_603 = temp_560;
                                            temp_575 = temp_603;
                                            if (!temp_602)
                                            {
                                                temp_604 = fma(temp_540, 9.15751007E-05, temp_500);
                                                temp_605 = fma(temp_540, 9.15751007E-05, temp_501);
                                                temp_606 = fma(temp_540, 3.05250323E-05, temp_501);
                                                temp_607 = fma(temp_540, -3.05250323E-05, temp_501);
                                                temp_608 = fma(temp_540, -9.15751007E-05, temp_501);
                                                temp_609 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_605, temp_604, temp_498), 0.0);
                                                temp_610 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_606, temp_604, temp_498), 0.0);
                                                temp_611 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_607, temp_604, temp_498), 0.0);
                                                temp_612 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_608, temp_604, temp_498), 0.0);
                                                temp_613 = fma(temp_540, 3.05250323E-05, temp_500);
                                                temp_614 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_605, temp_613, temp_498), 0.0);
                                                temp_615 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_606, temp_613, temp_498), 0.0);
                                                temp_616 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_607, temp_613, temp_498), 0.0);
                                                temp_617 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_608, temp_613, temp_498), 0.0);
                                                temp_618 = fma(temp_540, -3.05250323E-05, temp_500);
                                                temp_619 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_605, temp_618, temp_498), 0.0);
                                                temp_620 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_606, temp_618, temp_498), 0.0);
                                                temp_621 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_607, temp_618, temp_498), 0.0);
                                                temp_622 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_608, temp_618, temp_498), 0.0);
                                                temp_623 = temp_616 + (temp_615 + (temp_609 + temp_610 + temp_611 + temp_612 + temp_614)) + temp_617 + temp_619;
                                                temp_624 = fma(temp_540, -9.15751007E-05, temp_500);
                                                temp_625 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_605, temp_624, temp_498), 0.0);
                                                temp_626 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_606, temp_624, temp_498), 0.0);
                                                temp_627 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_607, temp_624, temp_498), 0.0);
                                                temp_628 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_608, temp_624, temp_498), 0.0);
                                                temp_629 = temp_621 + (temp_620 + temp_623) + temp_622 + temp_625 + temp_626 + temp_627 + temp_628;
                                                temp_561 = floatBitsToInt(temp_622);
                                                temp_562 = floatBitsToInt(temp_626);
                                                temp_563 = floatBitsToInt(temp_605);
                                                temp_564 = floatBitsToInt(temp_625);
                                                temp_565 = floatBitsToInt(temp_498);
                                                temp_566 = floatBitsToInt(temp_498);
                                                temp_453 = floatBitsToInt(temp_629);
                                                temp_454 = floatBitsToInt(temp_621);
                                                temp_455 = floatBitsToInt(temp_623);
                                                temp_456 = temp_447;
                                                temp_575 = temp_629 * 0.0625;
                                                temp_567 = floatBitsToInt(temp_606);
                                            }
                                        }
                                    }
                                }
                                temp_630 = temp_561;
                                temp_631 = temp_562;
                                temp_632 = temp_563;
                                temp_633 = temp_564;
                                temp_634 = temp_565;
                                temp_635 = temp_566;
                                temp_636 = temp_453;
                                temp_637 = temp_454;
                                temp_638 = temp_455;
                                temp_639 = temp_456;
                                temp_640 = temp_575;
                                temp_641 = temp_567;
                                temp_642 = temp_639;
                                temp_643 = temp_630;
                                temp_644 = temp_631;
                                temp_645 = temp_632;
                                temp_646 = temp_633;
                                temp_647 = temp_634;
                                temp_648 = temp_635;
                                temp_649 = temp_636;
                                temp_650 = temp_637;
                                temp_651 = temp_638;
                                temp_652 = temp_641;
                                if (!(!(int(temp_537) >= 2)))
                                {
                                    temp_653 = temp_545;
                                    if (!temp_653)
                                    {
                                        temp_654 = fma(temp_538, 6.10500647E-05, temp_500);
                                        temp_655 = fma(temp_538, 6.10500647E-05, temp_501);
                                        temp_656 = fma(temp_538, -6.10500647E-05, temp_501);
                                        temp_657 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_655, temp_654, temp_498), 0.0);
                                        temp_658 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_501, temp_654, temp_498), 0.0);
                                        temp_659 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_656, temp_654, temp_498), 0.0);
                                        temp_660 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_655, temp_500, temp_498), 0.0);
                                        temp_661 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_501, temp_500, temp_498), 0.0);
                                        temp_662 = fma(temp_538, -6.10500647E-05, temp_500);
                                        temp_663 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_656, temp_500, temp_498), 0.0);
                                        temp_664 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_655, temp_662, temp_498), 0.0);
                                        temp_665 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_501, temp_662, temp_498), 0.0);
                                        temp_666 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_656, temp_662, temp_498), 0.0);
                                        temp_643 = floatBitsToInt(temp_666);
                                        temp_644 = floatBitsToInt(temp_498);
                                        temp_645 = floatBitsToInt(temp_447);
                                        temp_646 = floatBitsToInt(temp_665);
                                        temp_647 = floatBitsToInt(temp_662);
                                        temp_507 = floatBitsToInt(temp_662);
                                        temp_648 = floatBitsToInt(temp_498);
                                        temp_667 = (temp_661 + (temp_657 + temp_658 + temp_659 + temp_660) + temp_663 + temp_664 + temp_665 + temp_666) * 0.111111112;
                                        temp_652 = floatBitsToInt(temp_447);
                                        temp_668 = true;
                                    }
                                }
                                if (!temp_668 || temp_653)
                                {
                                    if (!temp_653)
                                    {
                                        temp_669 = int(temp_537) != 1;
                                        temp_568 = temp_669;
                                        temp_569 = temp_669;
                                    }
                                    if (!temp_669 && !temp_653)
                                    {
                                        if (!temp_573)
                                        {
                                            temp_670 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_501, temp_500, temp_498), 0.0);
                                            temp_667 = temp_670;
                                            temp_668 = true;
                                        }
                                        else
                                        {
                                            temp_671 = uint((int(min(uint(int(temp_539) + -1), 3u)) << 2) + 16) >> 2;
                                            temp_672 = fp_c1.data[int(temp_671 >> 2)][int(temp_671) & 3];
                                            if (!(floatBitsToInt(temp_672) == 0x4470))
                                            {
                                                temp_673 = floatBitsToInt(temp_672) == 0x45F0;
                                                if (!temp_673)
                                                {
                                                    temp_674 = true;
                                                }
                                            }
                                            if (!temp_673)
                                            {
                                                if (!temp_674)
                                                {
                                                    temp_675 = fma(temp_538, 3.05250323E-05, temp_500);
                                                    temp_676 = fma(temp_538, 3.05250323E-05, temp_501);
                                                    temp_677 = fma(temp_538, -3.05250323E-05, temp_500);
                                                    temp_678 = fma(temp_538, -3.05250323E-05, temp_501);
                                                    temp_679 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_676, temp_675, temp_498), 0.0);
                                                    temp_680 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_678, temp_675, temp_498), 0.0);
                                                    temp_681 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_676, temp_677, temp_498), 0.0);
                                                    temp_682 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_678, temp_677, temp_498), 0.0);
                                                    temp_643 = floatBitsToInt(temp_680);
                                                    temp_644 = floatBitsToInt(temp_681);
                                                    temp_645 = floatBitsToInt(temp_447);
                                                    temp_646 = floatBitsToInt(temp_682);
                                                    temp_647 = floatBitsToInt(temp_677);
                                                    temp_506 = floatBitsToInt(temp_678);
                                                    temp_507 = floatBitsToInt(temp_675);
                                                    temp_667 = (temp_679 + temp_680 + temp_681 + temp_682) * 0.25;
                                                    temp_652 = floatBitsToInt(temp_447);
                                                    temp_668 = true;
                                                }
                                            }
                                            if (!temp_668 || temp_674 || temp_673)
                                            {
                                                if (!temp_674 || temp_673)
                                                {
                                                    temp_673 = false;
                                                    temp_683 = fma(temp_538, 6.10500647E-05, temp_500);
                                                    temp_684 = fma(temp_538, 6.10500647E-05, temp_501);
                                                    temp_685 = fma(temp_538, -6.10500647E-05, temp_501);
                                                    temp_686 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_684, temp_683, temp_498), 0.0);
                                                    temp_687 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_501, temp_683, temp_498), 0.0);
                                                    temp_688 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_685, temp_683, temp_498), 0.0);
                                                    temp_689 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_684, temp_500, temp_498), 0.0);
                                                    temp_690 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_501, temp_500, temp_498), 0.0);
                                                    temp_691 = fma(temp_538, -6.10500647E-05, temp_500);
                                                    temp_692 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_685, temp_500, temp_498), 0.0);
                                                    temp_693 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_684, temp_691, temp_498), 0.0);
                                                    temp_694 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_501, temp_691, temp_498), 0.0);
                                                    temp_695 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_685, temp_691, temp_498), 0.0);
                                                    temp_643 = floatBitsToInt(temp_695);
                                                    temp_644 = floatBitsToInt(temp_498);
                                                    temp_645 = floatBitsToInt(temp_447);
                                                    temp_646 = floatBitsToInt(temp_694);
                                                    temp_647 = floatBitsToInt(temp_691);
                                                    temp_507 = floatBitsToInt(temp_691);
                                                    temp_648 = floatBitsToInt(temp_498);
                                                    temp_667 = (temp_690 + (temp_686 + temp_687 + temp_688 + temp_689) + temp_692 + temp_693 + temp_694 + temp_695) * 0.111111112;
                                                    temp_652 = floatBitsToInt(temp_447);
                                                    temp_668 = true;
                                                }
                                                if (!temp_668 || temp_674)
                                                {
                                                    temp_674 = false;
                                                    temp_696 = int(temp_539) != 3;
                                                    if (temp_696)
                                                    {
                                                        temp_642 = 0.0;
                                                    }
                                                    temp_697 = temp_642;
                                                    temp_667 = temp_697;
                                                    temp_668 = temp_696;
                                                    if (!temp_668)
                                                    {
                                                        temp_698 = fma(temp_538, 9.15751007E-05, temp_500);
                                                        temp_699 = fma(temp_538, 9.15751007E-05, temp_501);
                                                        temp_700 = fma(temp_538, 3.05250323E-05, temp_501);
                                                        temp_701 = fma(temp_538, -3.05250323E-05, temp_501);
                                                        temp_702 = fma(temp_538, -9.15751007E-05, temp_501);
                                                        temp_703 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_699, temp_698, temp_498), 0.0);
                                                        temp_704 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_700, temp_698, temp_498), 0.0);
                                                        temp_705 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_701, temp_698, temp_498), 0.0);
                                                        temp_706 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_702, temp_698, temp_498), 0.0);
                                                        temp_707 = fma(temp_538, 3.05250323E-05, temp_500);
                                                        temp_708 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_699, temp_707, temp_498), 0.0);
                                                        temp_709 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_700, temp_707, temp_498), 0.0);
                                                        temp_710 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_701, temp_707, temp_498), 0.0);
                                                        temp_711 = temp_703 + temp_704 + temp_705;
                                                        temp_712 = fma(temp_538, -3.05250323E-05, temp_500);
                                                        temp_713 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_702, temp_707, temp_498), 0.0);
                                                        temp_714 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_700, temp_712, temp_498), 0.0);
                                                        temp_715 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_699, temp_712, temp_498), 0.0);
                                                        temp_716 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_701, temp_712, temp_498), 0.0);
                                                        temp_717 = fma(temp_538, -9.15751007E-05, temp_500);
                                                        temp_718 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_702, temp_712, temp_498), 0.0);
                                                        temp_719 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_699, temp_717, temp_498), 0.0);
                                                        temp_720 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_700, temp_717, temp_498), 0.0);
                                                        temp_721 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_701, temp_717, temp_498), 0.0);
                                                        temp_722 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_447) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_447) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_702, temp_717, temp_498), 0.0);
                                                        temp_723 = temp_714 + (temp_710 + (temp_709 + (temp_711 + temp_706 + temp_708)) + temp_713 + temp_715);
                                                        temp_724 = temp_716 + temp_723 + temp_718;
                                                        temp_725 = temp_724 + temp_719;
                                                        temp_643 = floatBitsToInt(temp_717);
                                                        temp_644 = floatBitsToInt(temp_717);
                                                        temp_645 = floatBitsToInt(temp_725);
                                                        temp_646 = floatBitsToInt(temp_498);
                                                        temp_647 = floatBitsToInt(temp_498);
                                                        temp_506 = floatBitsToInt(temp_447);
                                                        temp_507 = floatBitsToInt(temp_498);
                                                        temp_648 = floatBitsToInt(temp_717);
                                                        temp_649 = floatBitsToInt(temp_710);
                                                        temp_650 = floatBitsToInt(temp_711);
                                                        temp_651 = floatBitsToInt(temp_713);
                                                        temp_457 = floatBitsToInt(temp_723);
                                                        temp_458 = floatBitsToInt(temp_724);
                                                        temp_667 = (temp_725 + temp_720 + temp_721 + temp_722) * 0.0625;
                                                        temp_652 = floatBitsToInt(temp_721);
                                                        temp_668 = true;
                                                    }
                                                }
                                            }
                                        }
                                    }
                                    else
                                    {
                                        temp_653 = false;
                                        temp_726 = temp_568;
                                        temp_569 = temp_726;
                                        temp_667 = temp_640;
                                    }
                                }
                                temp_668 = false;
                                temp_727 = temp_643;
                                temp_728 = temp_644;
                                temp_729 = temp_645;
                                temp_730 = temp_646;
                                temp_731 = temp_647;
                                temp_732 = temp_506;
                                temp_733 = temp_507;
                                temp_734 = temp_569;
                                temp_735 = temp_648;
                                temp_736 = temp_649;
                                temp_737 = temp_650;
                                temp_738 = temp_651;
                                temp_739 = temp_457;
                                temp_740 = temp_458;
                                temp_741 = temp_667;
                                temp_742 = temp_652;
                                temp_518 = temp_727;
                                temp_530 = temp_728;
                                temp_531 = temp_729;
                                temp_532 = temp_730;
                                temp_533 = temp_731;
                                temp_508 = temp_732;
                                temp_509 = temp_733;
                                temp_534 = temp_734;
                                temp_459 = temp_735;
                                temp_461 = temp_736;
                                temp_462 = temp_737;
                                temp_463 = temp_738;
                                temp_464 = temp_558 * ((-(temp_640)) + 1.0);
                                temp_465 = temp_739;
                                temp_466 = temp_740;
                                temp_467 = ((-(temp_741)) + 1.0) * temp_570;
                                temp_542 = true;
                                temp_535 = temp_742;
                            }
                        }
                        temp_743 = temp_518;
                        temp_744 = temp_530;
                        temp_745 = temp_531;
                        temp_746 = temp_532;
                        temp_747 = temp_533;
                        temp_748 = temp_508;
                        temp_749 = temp_509;
                        temp_750 = temp_534;
                        temp_751 = temp_459;
                        temp_752 = temp_460;
                        temp_753 = temp_461;
                        temp_754 = temp_462;
                        temp_755 = temp_463;
                        temp_756 = temp_464;
                        temp_757 = temp_465;
                        temp_758 = temp_466;
                        temp_759 = temp_467;
                        temp_760 = temp_542;
                        temp_761 = temp_535;
                        temp_470 = temp_743;
                        temp_471 = temp_744;
                        temp_472 = temp_745;
                        temp_473 = temp_746;
                        temp_474 = temp_747;
                        temp_475 = temp_748;
                        temp_476 = temp_749;
                        temp_477 = temp_750;
                        temp_478 = temp_751;
                        temp_479 = temp_752;
                        temp_480 = temp_753;
                        temp_481 = temp_754;
                        temp_482 = temp_755;
                        temp_483 = temp_756;
                        temp_484 = temp_757;
                        temp_485 = temp_758;
                        temp_486 = temp_759;
                        temp_489 = temp_761;
                        if (temp_760)
                        {
                            temp_468 = max(intBitsToFloat(temp_441), temp_756);
                            temp_469 = min((-(temp_759)) + 1.0, temp_442);
                        }
                        temp_762 = floatBitsToInt(temp_468);
                        temp_763 = temp_469;
                        temp_487 = temp_762;
                        temp_488 = temp_763;
                    }
                }
                temp_764 = temp_470;
                temp_765 = temp_471;
                temp_766 = temp_472;
                temp_767 = temp_473;
                temp_768 = temp_474;
                temp_769 = temp_475;
                temp_770 = temp_476;
                temp_771 = temp_477;
                temp_772 = temp_478;
                temp_773 = temp_479;
                temp_774 = temp_480;
                temp_775 = temp_481;
                temp_776 = temp_482;
                temp_777 = temp_483;
                temp_778 = temp_484;
                temp_779 = temp_485;
                temp_780 = temp_486;
                temp_781 = temp_487;
                temp_782 = temp_488;
                temp_783 = temp_489;
                temp_384 = temp_764;
                temp_385 = temp_765;
                temp_386 = temp_766;
                temp_387 = temp_767;
                temp_388 = temp_768;
                temp_389 = temp_769;
                temp_390 = temp_770;
                temp_391 = temp_771;
                temp_392 = temp_772;
                temp_413 = temp_773;
                temp_414 = temp_774;
                temp_415 = temp_775;
                temp_416 = temp_776;
                temp_417 = temp_777;
                temp_418 = temp_778;
                temp_419 = temp_779;
                temp_420 = temp_780;
                temp_421 = intBitsToFloat(temp_781);
                temp_422 = temp_782;
                temp_393 = temp_783;
                temp_395 = temp_767;
                temp_396 = temp_768;
                temp_397 = temp_769;
                temp_398 = temp_770;
                if (temp_450 >= floatBitsToInt(temp_407))
                {
                    temp_784 = true;
                    if (temp_784)
                    {
                        break;
                    }
                }
            }
            while (true);
            temp_784 = false;
            temp_394 = intBitsToFloat(temp_781);
            temp_411 = temp_782;
        }
        temp_785 = temp_394;
        temp_786 = temp_411;
        temp_787 = temp_395;
        temp_788 = temp_396;
        temp_789 = temp_397;
        temp_790 = temp_398;
        temp_399 = temp_785;
        temp_405 = temp_786;
        temp_400 = temp_787;
        temp_401 = temp_788;
        temp_402 = temp_789;
        temp_403 = temp_790;
    }
    temp_791 = temp_399;
    temp_792 = temp_405;
    temp_793 = temp_400;
    temp_794 = temp_401;
    temp_795 = temp_402;
    temp_796 = temp_403;
    temp_797 = 1.0 / (fma(temp_177, fp_c3.data[40].z, fma(temp_176, fp_c3.data[40].x, temp_175 * fp_c3.data[40].y)) + fp_c3.data[40].w);
    temp_798 = 1.0 / (fma(temp_177, fp_c3.data[37].z, fma(temp_176, fp_c3.data[37].x, temp_175 * fp_c3.data[37].y)) + fp_c3.data[37].w);
    temp_799 = texture(fp_t_tcb_26, vec2((fma(temp_177, fp_c3.data[38].z, fma(temp_176, fp_c3.data[38].x, temp_175 * fp_c3.data[38].y)) + fp_c3.data[38].w) * temp_797, (fma(temp_177, fp_c3.data[39].z, fma(temp_176, fp_c3.data[39].x, temp_175 * fp_c3.data[39].y)) + fp_c3.data[39].w) * temp_797)).x;
    temp_800 = texture(fp_t_tcb_24, vec2((fma(temp_177, fp_c3.data[35].z, fma(temp_176, fp_c3.data[35].x, temp_175 * fp_c3.data[35].y)) + fp_c3.data[35].w) * temp_798, (fma(temp_177, fp_c3.data[36].z, fma(temp_176, fp_c3.data[36].x, temp_175 * fp_c3.data[36].y)) + fp_c3.data[36].w) * temp_798)).x;
    temp_801 = (min(max(0, int(trunc(log2(max(temp_42 * fp_c3.data[151].x, 1.0)) * 0.693147182 * fp_c3.data[150].w))), floatBitsToInt(fp_c3.data[149].z) + -1) * floatBitsToInt(fp_c3.data[148].y) + min(max(0, int(trunc(temp_41 * float(floatBitsToInt(fp_c3.data[148].x))))), floatBitsToInt(fp_c3.data[148].x) + -1) * floatBitsToInt(fp_c3.data[149].y) + min(max(0, int(trunc(temp_40 * float(floatBitsToInt(fp_c3.data[149].y))))), floatBitsToInt(fp_c3.data[149].y) + -1)) * floatBitsToInt(fp_c3.data[148].w) + floatBitsToInt(fp_c3.data[148].z) << 2;
    temp_802 = (-(clamp(fma(clamp(0.0 + temp_136, 0.0, 1.0), -0.5, 0.5), 0.0, 1.0))) + 1.0;
    temp_803 = temp_233 * 0.0199999996;
    temp_804 = clamp(0.0 + temp_233, 0.0, 1.0);
    temp_805 = clamp(fma(clamp(((-(temp_42)) + (-(fp_c6.data[61].x))) * fp_c6.data[61].y, 0.0, 1.0) * fp_c3.data[41].x, (-(temp_800)) + 1.0, ((-(temp_799)) + 1.0) * fp_c3.data[41].y), 0.0, 1.0);
    temp_806 = (-(temp_805)) + 1.0;
    temp_807 = min(int(fp_s0.data[int(uint(temp_801) >> 2)]), floatBitsToInt(fp_c6.data[113].x)) + 1;
    temp_808 = temp_807 > 0;
    temp_809 = clamp(0.0 + fma((-(temp_232)), temp_201, fma((-(temp_231)), temp_198, (-(temp_230 * temp_197)))), 0.0, 1.0);
    temp_810 = temp_805;
    temp_811 = temp_806;
    temp_812 = intBitsToFloat(temp_801);
    temp_813 = temp_793;
    temp_814 = temp_794;
    temp_815 = temp_795;
    temp_816 = temp_796;
    if (!temp_808)
    {
        temp_810 = 0.0;
        temp_811 = 0.0;
        temp_812 = 0.0;
    }
    temp_817 = temp_810;
    temp_818 = temp_811;
    temp_819 = temp_812;
    temp_820 = temp_817;
    temp_821 = temp_818;
    temp_822 = temp_819;
    if (!(!temp_808))
    {
        temp_823 = 0;
        temp_824 = 0.0;
        temp_825 = 0.0;
        temp_826 = 0.0;
        temp_827 = 0.0;
        temp_828 = 0.0;
        temp_829 = 0.0;
        temp_830 = 0.0;
        temp_831 = 0.0;
        temp_832 = 0.0;
        temp_833 = 0;
        temp_834 = 0;
        temp_835 = 0;
        temp_836 = 0.0;
        temp_837 = 0;
        temp_838 = 0;
        temp_839 = 0;
        temp_840 = 0.0;
        temp_841 = 0.0;
        temp_842 = 0.0;
        temp_843 = 0.0;
        temp_844 = 0.0;
        do
        {
            temp_845 = temp_823;
            temp_846 = temp_813;
            temp_847 = temp_824;
            temp_848 = temp_825;
            temp_849 = temp_826;
            temp_850 = temp_827;
            temp_851 = temp_828;
            temp_852 = temp_829;
            temp_853 = temp_830;
            temp_854 = temp_831;
            temp_855 = temp_814;
            temp_856 = temp_815;
            temp_857 = temp_816;
            temp_858 = temp_832;
            temp_859 = temp_833;
            temp_860 = temp_834;
            temp_861 = temp_835;
            temp_862 = temp_836;
            temp_863 = temp_837;
            temp_864 = temp_838;
            temp_865 = temp_839;
            temp_866 = temp_840;
            temp_867 = temp_841;
            temp_868 = temp_842;
            temp_869 = temp_843;
            temp_870 = temp_844;
            temp_871 = temp_845 != 0;
            temp_872 = temp_848;
            temp_873 = temp_847;
            temp_874 = floatBitsToInt(temp_850);
            temp_875 = temp_849;
            temp_876 = temp_846;
            temp_877 = temp_852;
            temp_878 = temp_853;
            temp_879 = temp_854;
            temp_880 = temp_855;
            temp_881 = temp_856;
            temp_882 = temp_857;
            temp_883 = temp_858;
            temp_884 = intBitsToFloat(temp_859);
            temp_885 = intBitsToFloat(temp_860);
            temp_886 = intBitsToFloat(temp_861);
            temp_887 = temp_862;
            temp_888 = intBitsToFloat(temp_863);
            temp_889 = intBitsToFloat(temp_864);
            temp_890 = intBitsToFloat(temp_865);
            temp_891 = temp_866;
            temp_892 = temp_867;
            temp_893 = temp_868;
            temp_894 = temp_869;
            temp_895 = temp_870;
            if (!temp_871)
            {
                temp_896 = (-(temp_231)) + (-(fp_c6.data[23].y));
                temp_897 = (-(temp_230)) + (-(fp_c6.data[23].x));
                temp_898 = (-(temp_232)) + (-(fp_c6.data[23].z));
                temp_899 = inversesqrt(fma(temp_898, temp_898, fma(temp_897, temp_897, temp_896 * temp_896)));
                temp_900 = temp_896 * temp_899;
                temp_901 = temp_897 * temp_899;
                temp_902 = temp_898 * temp_899;
                temp_877 = temp_91;
                temp_878 = 1.0;
                temp_879 = clamp(fma(temp_902, (-(fp_c6.data[23].z)), fma(temp_901, (-(fp_c6.data[23].x)), temp_900 * (-(fp_c6.data[23].y)))), 0.0, 1.0);
                temp_903 = 1;
                temp_892 = clamp(fma(temp_201, temp_902, fma(temp_197, temp_901, temp_198 * temp_900)), 0.0, 1.0);
                temp_904 = clamp(fma(temp_201, (-(fp_c6.data[23].z)), fma(temp_197, (-(fp_c6.data[23].x)), temp_198 * (-(fp_c6.data[23].y)))), 0.0, 1.0);
                temp_905 = temp_809;
                temp_906 = clamp(fma(min(min((-(max(temp_217, temp_791))) + 1.0, 1.0), 1.0), temp_806, fp_c7.data[0].z), 0.0, 1.0) * fp_c7.data[0].y;
                temp_907 = temp_89;
                temp_908 = temp_90;
            }
            else
            {
                temp_909 = int(fp_s0.data[int(uint(temp_801 + 4) >> 2)]) + 0x3FFFFFFF + temp_845 + floatBitsToInt(fp_c3.data[149].x) << 2;
                temp_910 = temp_909 + floatBitsToInt(fp_c0.data[81].x);
                temp_911 = uintBitsToFloat(fp_s0.data[int(uint(temp_909) >> 2)]);
                temp_912 = uintBitsToFloat(fp_s1.data[int(uint(floatBitsToInt(temp_911) * 96 + 16) >> 2)]);
                temp_913 = floatBitsToInt(temp_912) != 5;
                temp_914 = intBitsToFloat(floatBitsToInt(fp_c0.data[81].y) + (uint(temp_910) < uint(temp_909) ? 1 : 0));
                temp_915 = intBitsToFloat(temp_910);
                temp_876 = floatBitsToInt(temp_911);
                if (!temp_913)
                {
                    temp_914 = temp_848;
                    temp_872 = temp_849;
                    temp_873 = temp_850;
                    temp_874 = 0;
                    temp_875 = temp_851;
                    temp_915 = temp_847;
                }
                temp_916 = temp_914;
                temp_917 = temp_872;
                temp_918 = temp_873;
                temp_919 = temp_874;
                temp_920 = temp_875;
                temp_921 = temp_915;
                temp_903 = temp_919;
                temp_904 = temp_920;
                temp_905 = temp_918;
                temp_906 = temp_917;
                temp_907 = temp_921;
                temp_908 = temp_916;
                if (!(!temp_913))
                {
                    temp_922 = floatBitsToInt(temp_911) * 96 + 32;
                    temp_923 = temp_922 + 16;
                    temp_924 = temp_922 + 32;
                    temp_925 = temp_922 + 48;
                    temp_926 = uintBitsToFloat(fp_s1.data[int(uint(temp_922 + 64 + 4) >> 2)]);
                    temp_927 = uintBitsToFloat(fp_s1.data[int(uint(temp_922) >> 2)]);
                    temp_928 = uintBitsToFloat(fp_s1.data[int(uint(temp_922 + 4) >> 2)]);
                    temp_929 = uintBitsToFloat(fp_s1.data[int(uint(temp_922 + 8) >> 2)]);
                    temp_930 = uintBitsToFloat(fp_s1.data[int(uint(temp_922 + 12) >> 2)]);
                    temp_931 = uintBitsToFloat(fp_s1.data[int(uint(temp_923) >> 2)]);
                    temp_932 = uintBitsToFloat(fp_s1.data[int(uint(temp_923 + 4) >> 2)]);
                    temp_933 = uintBitsToFloat(fp_s1.data[int(uint(temp_923 + 8) >> 2)]);
                    temp_934 = uintBitsToFloat(fp_s1.data[int(uint(temp_923 + 12) >> 2)]);
                    temp_935 = uintBitsToFloat(fp_s1.data[int(uint(temp_924) >> 2)]);
                    temp_936 = uintBitsToFloat(fp_s1.data[int(uint(temp_924 + 4) >> 2)]);
                    temp_937 = uintBitsToFloat(fp_s1.data[int(uint(temp_924 + 8) >> 2)]);
                    temp_938 = uintBitsToFloat(fp_s1.data[int(uint(temp_924 + 12) >> 2)]);
                    temp_939 = uintBitsToFloat(fp_s1.data[int(uint(temp_925 + 4) >> 2)]);
                    temp_940 = uintBitsToFloat(fp_s1.data[int(uint(temp_925 + 8) >> 2)]);
                    temp_941 = uintBitsToFloat(fp_s1.data[int(uint(temp_925 + 12) >> 2)]);
                    temp_942 = temp_938;
                    temp_943 = temp_934;
                    temp_944 = temp_941;
                    temp_945 = floatBitsToInt(temp_938);
                    temp_946 = floatBitsToInt(temp_941);
                    temp_877 = temp_929;
                    temp_880 = floatBitsToInt(temp_939);
                    temp_881 = floatBitsToInt(temp_940);
                    temp_882 = floatBitsToInt(temp_941);
                    temp_907 = temp_927;
                    temp_908 = temp_928;
                    if (!(floatBitsToInt(temp_912) != 0))
                    {
                        temp_947 = temp_65 + (-(temp_932));
                        temp_948 = temp_56 + (-(temp_931));
                        temp_949 = temp_57 + (-(temp_933));
                        temp_950 = fma(temp_949, temp_949, fma(temp_948, temp_948, temp_947 * temp_947));
                        temp_951 = temp_947 * inversesqrt(temp_950);
                        temp_952 = temp_948 * inversesqrt(temp_950);
                        temp_953 = temp_949 * inversesqrt(temp_950);
                        temp_954 = (-(temp_231)) + (-(temp_951));
                        temp_955 = (-(temp_230)) + (-(temp_952));
                        temp_956 = (-(temp_232)) + (-(temp_953));
                        temp_957 = fma(temp_956, temp_956, fma(temp_955, temp_955, temp_954 * temp_954));
                        temp_958 = temp_930 * sqrt(temp_950) * (temp_930 * sqrt(temp_950));
                        temp_959 = clamp(fma(temp_201, (-(temp_953)), fma(temp_197, (-(temp_952)), temp_198 * (-(temp_951)))), 0.0, 1.0);
                        temp_960 = temp_954 * inversesqrt(temp_957);
                        temp_961 = temp_955 * inversesqrt(temp_957);
                        temp_962 = temp_956 * inversesqrt(temp_957);
                        temp_963 = clamp(fma((-(temp_958)), temp_958, 1.0), 0.0, 1.0) * clamp(fma((-(temp_958)), temp_958, 1.0), 0.0, 1.0) * (1.0 / fma(temp_937, temp_950, fma(temp_936, sqrt(temp_950), temp_935)));
                        temp_964 = clamp(fma((-(temp_953)), temp_962, fma((-(temp_952)), temp_961, temp_951 * (-(temp_960)))), 0.0, 1.0);
                        temp_965 = clamp(fma(temp_201, temp_962, fma(temp_197, temp_961, temp_198 * temp_960)), 0.0, 1.0);
                        temp_876 = floatBitsToInt(temp_961);
                        temp_878 = temp_963;
                        temp_879 = temp_964;
                        temp_880 = floatBitsToInt(temp_960);
                        temp_881 = floatBitsToInt(temp_956);
                        temp_882 = floatBitsToInt(temp_957);
                        temp_883 = temp_963;
                        temp_884 = 1.0;
                        temp_885 = temp_927;
                        temp_886 = temp_928;
                        temp_887 = temp_929;
                        temp_888 = temp_809;
                        temp_889 = temp_959;
                        temp_890 = temp_965;
                        temp_891 = temp_964;
                        temp_903 = 1;
                        temp_892 = temp_965;
                        temp_904 = temp_959;
                        temp_905 = temp_809;
                        temp_906 = 1.0;
                    }
                    else if (!(floatBitsToInt(temp_912) != 1))
                    {
                        temp_966 = temp_65 + (-(temp_932));
                        temp_967 = temp_56 + (-(temp_931));
                        temp_968 = temp_57 + (-(temp_933));
                        temp_969 = fma(temp_968, temp_968, fma(temp_967, temp_967, temp_966 * temp_966));
                        temp_970 = temp_966 * inversesqrt(temp_969);
                        temp_971 = temp_967 * inversesqrt(temp_969);
                        temp_972 = temp_968 * inversesqrt(temp_969);
                        temp_973 = (-(temp_231)) + (-(temp_970));
                        temp_974 = (-(temp_230)) + (-(temp_971));
                        temp_975 = (-(temp_232)) + (-(temp_972));
                        temp_976 = fma(temp_940, temp_972, fma(uintBitsToFloat(fp_s1.data[int(uint(temp_925) >> 2)]), temp_971, temp_939 * temp_970));
                        temp_977 = clamp(sqrt(temp_969) * (1.0 / temp_926), 0.0, 1.0);
                        temp_978 = inversesqrt(fma(temp_975, temp_975, fma(temp_974, temp_974, temp_973 * temp_973)));
                        temp_979 = !(temp_976 < temp_938);
                        temp_980 = temp_977 * temp_977;
                        temp_981 = temp_973 * temp_978;
                        temp_982 = temp_974 * temp_978;
                        temp_983 = temp_975 * temp_978;
                        temp_984 = temp_978;
                        temp_985 = temp_970;
                        temp_986 = temp_976;
                        if (!temp_979)
                        {
                            temp_984 = 0.0;
                        }
                        temp_987 = temp_984;
                        temp_988 = temp_970 * (-(temp_981));
                        temp_989 = temp_987;
                        temp_990 = temp_987;
                        temp_880 = floatBitsToInt(temp_988);
                        if (!(!temp_979))
                        {
                            temp_991 = !(temp_934 < temp_976);
                            if (temp_991)
                            {
                                temp_942 = (-(temp_938)) + temp_976;
                                temp_943 = temp_934 + (-(temp_938));
                            }
                            temp_992 = temp_942;
                            temp_993 = temp_943;
                            temp_994 = temp_987;
                            temp_995 = temp_992;
                            if (temp_991)
                            {
                                temp_994 = 1.0 / temp_993;
                            }
                            temp_996 = temp_994;
                            if (temp_991)
                            {
                                temp_989 = temp_996;
                            }
                            temp_997 = temp_989;
                            temp_998 = temp_997;
                            if (temp_991)
                            {
                                temp_995 = clamp(temp_992 * temp_997, 0.0, 1.0);
                            }
                            temp_999 = temp_995;
                            temp_945 = floatBitsToInt(temp_999);
                            if (!temp_991)
                            {
                                temp_998 = 1.0;
                            }
                            temp_1000 = temp_998;
                            temp_1001 = temp_970;
                            temp_1002 = temp_1000;
                            if (temp_991)
                            {
                                temp_1001 = log2(abs(temp_999));
                            }
                            temp_1003 = temp_1001;
                            if (temp_991)
                            {
                                temp_985 = temp_1003;
                            }
                            temp_1004 = temp_985;
                            if (temp_991)
                            {
                                temp_944 = temp_941 * temp_1004;
                            }
                            temp_1005 = temp_944;
                            temp_1006 = temp_1000;
                            temp_946 = floatBitsToInt(temp_1005);
                            if (temp_991)
                            {
                                temp_1006 = exp2(temp_1005);
                            }
                            temp_1007 = temp_1006;
                            if (temp_991)
                            {
                                temp_1002 = temp_1007;
                            }
                            temp_1008 = temp_1002;
                            temp_990 = temp_1008;
                        }
                        temp_1009 = temp_945;
                        temp_1010 = temp_946;
                        temp_1011 = temp_990;
                        temp_1012 = temp_1011 > 0.0;
                        temp_1013 = clamp(fma((-(temp_972)), temp_983, fma((-(temp_971)), temp_982, temp_988)), 0.0, 1.0);
                        temp_1014 = clamp(fma(temp_201, (-(temp_972)), fma(temp_197, (-(temp_971)), temp_198 * (-(temp_970)))), 0.0, 1.0);
                        temp_1015 = clamp(fma(temp_201, temp_983, fma(temp_197, temp_982, temp_198 * temp_981)), 0.0, 1.0);
                        temp_876 = temp_1009;
                        temp_881 = floatBitsToInt(temp_1014);
                        temp_882 = temp_1010;
                        temp_885 = temp_927;
                        temp_886 = temp_928;
                        temp_887 = temp_929;
                        temp_890 = temp_1015;
                        temp_891 = temp_1013;
                        if (!temp_1012)
                        {
                            temp_986 = 0.0;
                        }
                        temp_1016 = temp_986;
                        temp_1017 = temp_1016;
                        if (!(!temp_1012))
                        {
                            temp_1018 = temp_930 * sqrt(temp_969) * (temp_930 * sqrt(temp_969));
                            temp_1017 = clamp(fma((-(temp_1018)), temp_1018, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1018)), temp_1018, 1.0), 0.0, 1.0) * (1.0 / fma(temp_937, temp_969, fma(temp_936, sqrt(temp_969), temp_935))) * temp_1011;
                        }
                        temp_1019 = temp_1017;
                        temp_1020 = (temp_926 != 0.0 ? temp_980 * (temp_980 * temp_980) * fma(temp_977, -6.0, 7.0) : 1.0) * temp_1019;
                        temp_878 = temp_1020;
                        temp_879 = temp_1013;
                        temp_883 = temp_1020;
                        temp_884 = 1.0;
                        temp_888 = temp_809;
                        temp_889 = temp_1014;
                        temp_903 = 1;
                        temp_892 = temp_1015;
                        temp_904 = temp_1014;
                        temp_905 = temp_809;
                        temp_906 = 1.0;
                    }
                    else
                    {
                        temp_1021 = fp_c5.data[15].x * fp_c5.data[15].x;
                        temp_1022 = fma((-(temp_232)), temp_201, fma((-(temp_231)), temp_198, (-(temp_230 * temp_197))));
                        temp_876 = floatBitsToInt(temp_1022);
                        if (!(floatBitsToInt(temp_912) != 2))
                        {
                            temp_1023 = temp_65 + (-(temp_932));
                            temp_1024 = temp_56 + (-(temp_931));
                            temp_1025 = temp_57 + (-(temp_933));
                            temp_1026 = temp_1022 * 2.0;
                            temp_1027 = fma(temp_197, temp_1026, temp_230);
                            temp_1028 = fma(temp_201, temp_1026, temp_232);
                            temp_1029 = fma(temp_1025, temp_1025, fma(temp_1024, temp_1024, temp_1023 * temp_1023));
                            temp_1030 = temp_930 * sqrt(temp_1029) * (temp_930 * sqrt(temp_1029));
                            temp_1031 = sqrt(temp_1029) * inversesqrt(temp_1029);
                            temp_1032 = fma(temp_198, temp_1026, temp_231);
                            temp_1033 = temp_1024 * temp_1031;
                            temp_1034 = temp_1023 * temp_1031;
                            temp_1035 = temp_1025 * temp_1031;
                            temp_1036 = fma((-(temp_1035)), temp_1028, fma((-(temp_1034)), temp_1032, (-(temp_1033 * temp_1027))));
                            temp_1037 = fma(temp_1032, temp_1036, temp_1034);
                            temp_1038 = fma(temp_1027, temp_1036, temp_1033);
                            temp_1039 = fma(temp_1028, temp_1036, temp_1035);
                            temp_1040 = temp_934 * sqrt(temp_1029);
                            temp_1041 = clamp(0.0 + 1.0 / (temp_934 * sqrt(fma(temp_1039, temp_1039, fma(temp_1038, temp_1038, temp_1037 * temp_1037)))), 0.0, 1.0);
                            temp_1042 = fma(temp_1037, temp_1041, (-(temp_1034)));
                            temp_1043 = fma(temp_1038, temp_1041, (-(temp_1033)));
                            temp_1044 = fma(temp_1039, temp_1041, (-(temp_1035)));
                            temp_1045 = inversesqrt(fma(temp_1044, temp_1044, fma(temp_1043, temp_1043, temp_1042 * temp_1042)));
                            temp_1046 = temp_1042 * temp_1045;
                            temp_1047 = temp_1043 * temp_1045;
                            temp_1048 = temp_1044 * temp_1045;
                            temp_1049 = 1.0 / clamp(fma(1.0 / temp_1040, 0.333333343, temp_1021), 0.0, 1.0);
                            temp_1050 = (-(temp_231)) + temp_1046;
                            temp_1051 = (-(temp_230)) + temp_1047;
                            temp_1052 = (-(temp_232)) + temp_1048;
                            temp_1053 = clamp(fma(temp_201, temp_1048, fma(temp_197, temp_1047, temp_198 * temp_1046)), 0.0, 1.0);
                            temp_1054 = inversesqrt(fma(temp_1052, temp_1052, fma(temp_1051, temp_1051, temp_1050 * temp_1050)));
                            temp_1055 = temp_1050 * temp_1054;
                            temp_1056 = temp_1051 * temp_1054;
                            temp_1057 = temp_1052 * temp_1054;
                            temp_1058 = clamp(fma((-(temp_1030)), temp_1030, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1030)), temp_1030, 1.0), 0.0, 1.0) * (temp_1049 * temp_1021 * (temp_1049 * temp_1021) * (1.0 / (max(temp_1040, 1.0) * max(temp_1040, 1.0))));
                            temp_1059 = fma(temp_1047, temp_1056, temp_1046 * temp_1055);
                            temp_1060 = clamp(fma(temp_1048, temp_1057, temp_1059), 0.0, 1.0);
                            temp_1061 = clamp(fma(temp_201, temp_1057, fma(temp_197, temp_1056, temp_198 * temp_1055)), 0.0, 1.0);
                            temp_876 = floatBitsToInt(temp_1055);
                            temp_878 = temp_1058;
                            temp_879 = temp_1060;
                            temp_880 = floatBitsToInt(temp_1049);
                            temp_881 = floatBitsToInt(temp_1059);
                            temp_882 = floatBitsToInt(temp_1041);
                            temp_883 = temp_1058;
                            temp_884 = 1.0;
                            temp_885 = temp_927;
                            temp_886 = temp_928;
                            temp_887 = temp_929;
                            temp_888 = temp_809;
                            temp_889 = temp_1053;
                            temp_890 = temp_1061;
                            temp_891 = temp_1060;
                            temp_903 = 1;
                            temp_892 = temp_1061;
                            temp_904 = temp_1053;
                            temp_905 = temp_809;
                            temp_906 = 1.0;
                        }
                        else
                        {
                            temp_1062 = uint((int(min(uint(floatBitsToInt(temp_912) + -100), 4u)) << 2) + 32) >> 2;
                            temp_1063 = fp_c1.data[int(temp_1062 >> 2)][int(temp_1062) & 3];
                            if (!(floatBitsToInt(temp_1063) == 0x66D0))
                            {
                                temp_1064 = floatBitsToInt(temp_1063) == 0x6CA0;
                                if (!temp_1064)
                                {
                                    temp_1065 = true;
                                }
                            }
                            if (!temp_1064)
                            {
                                if (!temp_1065)
                                {
                                    temp_1066 = temp_65 + (-(temp_932));
                                    temp_1067 = temp_56 + (-(temp_931));
                                    temp_1068 = temp_57 + (-(temp_933));
                                    temp_1069 = temp_1022 * 2.0;
                                    temp_1070 = fma(temp_197, temp_1069, temp_230);
                                    temp_1071 = fma(temp_198, temp_1069, temp_231);
                                    temp_1072 = fma(temp_1068, temp_1068, fma(temp_1067, temp_1067, temp_1066 * temp_1066));
                                    temp_1073 = temp_930 * sqrt(temp_1072) * (temp_930 * sqrt(temp_1072));
                                    temp_1074 = sqrt(temp_1072) * inversesqrt(temp_1072);
                                    temp_1075 = temp_1067 * temp_1074;
                                    temp_1076 = temp_1066 * temp_1074;
                                    temp_1077 = temp_1068 * temp_1074;
                                    temp_1078 = fma(temp_201, temp_1069, temp_232);
                                    temp_1079 = fma((-(temp_1077)), temp_1078, fma((-(temp_1076)), temp_1071, (-(temp_1075 * temp_1070))));
                                    temp_1080 = fma(temp_1071, temp_1079, temp_1076);
                                    temp_1081 = fma(temp_1070, temp_1079, temp_1075);
                                    temp_1082 = fma(temp_1078, temp_1079, temp_1077);
                                    temp_1083 = clamp(0.0 + 1.0 / (temp_934 * sqrt(fma(temp_1082, temp_1082, fma(temp_1081, temp_1081, temp_1080 * temp_1080)))), 0.0, 1.0);
                                    temp_1084 = fma(temp_1080, temp_1083, (-(temp_1076)));
                                    temp_1085 = fma(temp_1081, temp_1083, (-(temp_1075)));
                                    temp_1086 = fma(temp_1082, temp_1083, (-(temp_1077)));
                                    temp_1087 = 1.0 / clamp(fma(1.0 / (temp_934 * sqrt(temp_1072)), 0.333333343, temp_1021), 0.0, 1.0);
                                    temp_1088 = inversesqrt(fma(temp_1086, temp_1086, fma(temp_1085, temp_1085, temp_1084 * temp_1084)));
                                    temp_1089 = temp_1084 * temp_1088;
                                    temp_1090 = temp_1086 * temp_1088;
                                    temp_1091 = temp_1085 * temp_1088;
                                    temp_1092 = (-(temp_231)) + temp_1089;
                                    temp_1093 = (-(temp_232)) + temp_1090;
                                    temp_1094 = (-(temp_230)) + temp_1091;
                                    temp_1095 = clamp(fma(temp_201, temp_1090, fma(temp_197, temp_1091, temp_198 * temp_1089)), 0.0, 1.0);
                                    temp_1096 = inversesqrt(fma(temp_1093, temp_1093, fma(temp_1094, temp_1094, temp_1092 * temp_1092)));
                                    temp_1097 = clamp(fma((-(temp_1073)), temp_1073, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1073)), temp_1073, 1.0), 0.0, 1.0) * (temp_1087 * temp_1021 * (temp_1087 * temp_1021) * (fma(clamp(fma(fp_c5.data[15].x, 2.12765956, -0.0638297871), 0.0, 1.0), 0.670000017, 0.0299999993) * (1.0 / fma(max((-(temp_926)) + sqrt(temp_1072), 0.00100000005), max((-(temp_926)) + sqrt(temp_1072), 0.00100000005), 1.0))));
                                    temp_1098 = temp_1092 * temp_1096;
                                    temp_1099 = temp_1094 * temp_1096;
                                    temp_1100 = temp_1093 * temp_1096;
                                    temp_1101 = clamp(fma(temp_1090, temp_1100, fma(temp_1091, temp_1099, temp_1089 * temp_1098)), 0.0, 1.0);
                                    temp_1102 = clamp(fma(temp_201, temp_1100, fma(temp_197, temp_1099, temp_198 * temp_1098)), 0.0, 1.0);
                                    temp_876 = floatBitsToInt(temp_1093);
                                    temp_878 = temp_1097;
                                    temp_879 = temp_1101;
                                    temp_880 = floatBitsToInt(temp_1098);
                                    temp_881 = floatBitsToInt(fp_c5.data[15].x);
                                    temp_882 = floatBitsToInt(temp_1087);
                                    temp_883 = temp_1097;
                                    temp_884 = 1.0;
                                    temp_885 = temp_927;
                                    temp_886 = temp_928;
                                    temp_887 = temp_929;
                                    temp_888 = temp_809;
                                    temp_889 = temp_1095;
                                    temp_890 = temp_1102;
                                    temp_891 = temp_1101;
                                    temp_903 = 1;
                                    temp_892 = temp_1102;
                                    temp_904 = temp_1095;
                                    temp_905 = temp_809;
                                    temp_906 = 1.0;
                                }
                            }
                            if (false || temp_1065 || temp_1064)
                            {
                                if (!temp_1065 || temp_1064)
                                {
                                    temp_1064 = false;
                                    temp_877 = 0.0;
                                    temp_878 = 0.0;
                                    temp_879 = 0.0;
                                    temp_883 = 0.0;
                                    temp_884 = 0.0;
                                    temp_885 = 0.0;
                                    temp_886 = 0.0;
                                    temp_887 = 0.0;
                                    temp_888 = 0.0;
                                    temp_889 = 0.0;
                                    temp_890 = 0.0;
                                    temp_891 = 0.0;
                                    temp_903 = 0;
                                    temp_892 = 0.0;
                                    temp_904 = 0.0;
                                    temp_905 = 0.0;
                                    temp_906 = 0.0;
                                    temp_907 = 0.0;
                                    temp_908 = 0.0;
                                }
                                if (false || temp_1065)
                                {
                                    temp_1065 = false;
                                    if (!(!(floatBitsToInt(temp_912) != 103)))
                                    {
                                        temp_877 = temp_862;
                                        temp_878 = temp_858;
                                        temp_879 = temp_866;
                                        temp_903 = 0;
                                        temp_892 = intBitsToFloat(temp_865);
                                        temp_904 = intBitsToFloat(temp_864);
                                        temp_905 = intBitsToFloat(temp_863);
                                        temp_906 = intBitsToFloat(temp_859);
                                        temp_907 = intBitsToFloat(temp_860);
                                        temp_908 = intBitsToFloat(temp_861);
                                    }
                                    else
                                    {
                                        temp_1103 = temp_65 + (-(temp_932));
                                        temp_1104 = temp_56 + (-(temp_931));
                                        temp_1105 = temp_57 + (-(temp_933));
                                        temp_1106 = inversesqrt(fma(temp_1105, temp_1105, fma(temp_1104, temp_1104, temp_1103 * temp_1103)));
                                        temp_1107 = temp_1103 * temp_1106;
                                        temp_1108 = temp_1104 * temp_1106;
                                        temp_1109 = temp_1105 * temp_1106;
                                        temp_1110 = (-(temp_231)) + (-(temp_1107));
                                        temp_1111 = (-(temp_230)) + (-(temp_1108));
                                        temp_1112 = (-(temp_232)) + (-(temp_1109));
                                        temp_1113 = clamp(fma(temp_201, (-(temp_1109)), fma(temp_197, (-(temp_1108)), temp_198 * (-(temp_1107)))), 0.0, 1.0);
                                        temp_1114 = inversesqrt(fma(temp_1112, temp_1112, fma(temp_1111, temp_1111, temp_1110 * temp_1110)));
                                        temp_1115 = temp_1110 * temp_1114;
                                        temp_1116 = temp_1111 * temp_1114;
                                        temp_1117 = temp_1112 * temp_1114;
                                        temp_1118 = clamp(fma((-(temp_1109)), temp_1117, fma((-(temp_1108)), temp_1116, temp_1107 * (-(temp_1115)))), 0.0, 1.0);
                                        temp_1119 = clamp(fma(temp_201, temp_1117, fma(temp_197, temp_1116, temp_198 * temp_1115)), 0.0, 1.0);
                                        temp_878 = 0.0;
                                        temp_879 = temp_1118;
                                        temp_883 = 0.0;
                                        temp_884 = 1.0;
                                        temp_885 = temp_927;
                                        temp_886 = temp_928;
                                        temp_887 = temp_929;
                                        temp_888 = temp_809;
                                        temp_889 = temp_1113;
                                        temp_890 = temp_1119;
                                        temp_891 = temp_1118;
                                        temp_903 = 1;
                                        temp_892 = temp_1119;
                                        temp_904 = temp_1113;
                                        temp_905 = temp_809;
                                        temp_906 = 1.0;
                                    }
                                }
                            }
                        }
                    }
                }
            }
            temp_1120 = temp_876;
            temp_1121 = temp_877;
            temp_1122 = temp_878;
            temp_1123 = temp_879;
            temp_1124 = temp_880;
            temp_1125 = temp_881;
            temp_1126 = temp_882;
            temp_1127 = temp_883;
            temp_1128 = floatBitsToInt(temp_884);
            temp_1129 = floatBitsToInt(temp_885);
            temp_1130 = floatBitsToInt(temp_886);
            temp_1131 = temp_887;
            temp_1132 = floatBitsToInt(temp_888);
            temp_1133 = floatBitsToInt(temp_889);
            temp_1134 = floatBitsToInt(temp_890);
            temp_1135 = temp_891;
            temp_1136 = temp_903;
            temp_1137 = temp_892;
            temp_1138 = temp_904;
            temp_1139 = temp_905;
            temp_1140 = temp_906;
            temp_1141 = temp_907;
            temp_1142 = temp_908;
            temp_829 = temp_1121;
            temp_830 = temp_1122;
            temp_831 = temp_1123;
            temp_832 = temp_1127;
            temp_833 = temp_1128;
            temp_834 = temp_1129;
            temp_835 = temp_1130;
            temp_836 = temp_1131;
            temp_837 = temp_1132;
            temp_838 = temp_1133;
            temp_839 = temp_1134;
            temp_840 = temp_1135;
            temp_841 = temp_1137;
            temp_1143 = temp_1120;
            temp_1144 = temp_1124;
            temp_1145 = temp_1125;
            temp_1146 = temp_1126;
            if (!(!((temp_1136 & 1) != 0)))
            {
                temp_1147 = fp_c5.data[15].x * fp_c5.data[15].x;
                temp_1148 = fma(0.5, fp_c5.data[15].x, 0.5) * fma(0.5, fp_c5.data[15].x, 0.5) * 0.5;
                temp_1149 = (-(temp_1148)) + 1.0;
                temp_1150 = 1.0 / fma(temp_1149, temp_1139, temp_1148);
                temp_1151 = (-(temp_803)) + temp_804;
                temp_1152 = 1.0 / max(fma(fma(temp_1147 * temp_1147, temp_1137, (-(temp_1137))), temp_1137, 1.0), 9.99999997E-07) * temp_1147 * (1.0 / max(fma(fma(temp_1147 * temp_1147, temp_1137, (-(temp_1137))), temp_1137, 1.0), 9.99999997E-07) * temp_1147) * 0.318309873 * max(0.0, 1.0 / fma(temp_1149, temp_1138, temp_1148) * temp_1150 * 0.25);
                temp_1153 = fma(exp2(fma(temp_1123, -5.55472994, -6.98316002) * temp_1123), temp_1151, temp_803) * (temp_1152 * temp_1138) * ((temp_871 ? temp_802 * fma(temp_792, 0.800000012, 0.200000003) : 1.0) * temp_1122);
                temp_1154 = temp_1140 * temp_1153;
                temp_1143 = floatBitsToInt(temp_1151);
                temp_1144 = floatBitsToInt(temp_1150);
                temp_1145 = floatBitsToInt(temp_1153);
                temp_1146 = floatBitsToInt(temp_1152);
                temp_893 = fma(temp_1141, temp_1154, temp_868);
                temp_894 = fma(temp_1142, temp_1154, temp_869);
                temp_895 = fma(temp_1121, temp_1154, temp_870);
            }
            temp_1155 = temp_1143;
            temp_1156 = temp_1144;
            temp_1157 = temp_1145;
            temp_1158 = temp_1146;
            temp_1159 = temp_893;
            temp_1160 = temp_894;
            temp_1161 = temp_895;
            temp_1162 = temp_845 + 1;
            temp_823 = temp_1162;
            temp_813 = temp_1155;
            temp_824 = temp_1141;
            temp_825 = temp_1142;
            temp_826 = temp_1140;
            temp_827 = temp_1139;
            temp_828 = temp_1138;
            temp_814 = temp_1156;
            temp_815 = temp_1157;
            temp_816 = temp_1158;
            temp_842 = temp_1159;
            temp_843 = temp_1160;
            temp_844 = temp_1161;
            if (temp_1162 >= temp_807)
            {
                temp_1163 = true;
                if (temp_1163)
                {
                    break;
                }
            }
        }
        while (true);
        temp_1163 = false;
        temp_820 = temp_1159;
        temp_821 = temp_1160;
        temp_822 = temp_1161;
    }
    temp_1164 = temp_820;
    temp_1165 = temp_821;
    temp_1166 = temp_822;
    temp_1167 = log2(fp_c6.data[95].x);
    temp_1168 = sqrt(temp_43) * temp_46;
    temp_1169 = 1.0 / fp_c6.data[95].z;
    temp_1170 = 1.0 / (((-(temp_1167)) + log2(fp_c6.data[95].y)) * 0.693147182);
    temp_1171 = gl_FragCoord.x * fp_c3.data[18].z;
    temp_1172 = gl_FragCoord.y * fp_c3.data[18].w;
    temp_1173 = 1.0 / max(abs(temp_114), max(abs(temp_111), abs(temp_162)));
    temp_1174 = texture(fp_t_tcb_18, vec3(temp_1171 * fp_c6.data[96].x, temp_1172 * fp_c6.data[96].y, exp2(log2(abs(((-(temp_1167)) + log2(min(max((-(temp_1168)), fp_c6.data[95].x), fp_c6.data[95].y))) * 0.693147182 * temp_1170)) * temp_1169) * fp_c6.data[96].z)).x;
    temp_1175 = textureLod(fp_t_tcb_28, vec3(temp_111 * temp_1173, temp_162 * temp_1173, temp_114 * (-(temp_1173))), fp_c5.data[15].x * fp_c6.data[97].x).xyzw;
    temp_1176 = ((-(fp_c5.data[15].x)) + 1.0) * ((-(fp_c5.data[15].x)) + 1.0) * (((-(fp_c5.data[15].x)) + 1.0) * ((-(fp_c5.data[15].x)) + 1.0));
    temp_1177 = clamp(0.0 + min(temp_1176 * fma(temp_1176, 1.89499998, -0.168799996), fma(temp_809, fma(temp_809, fma(temp_809, -5.06899977, 8.40400028), -4.85300016), 0.9903)), 0.0, 1.0);
    temp_1178 = fma(fp_c6.data[94].z, fp_c3.data[0].z, fma(fp_c6.data[94].x, fp_c3.data[0].x, fp_c6.data[94].y * fp_c3.data[0].y));
    temp_1179 = fma(fp_c6.data[94].z, fp_c3.data[1].z, fma(fp_c6.data[94].x, fp_c3.data[1].x, fp_c6.data[94].y * fp_c3.data[1].y));
    temp_1180 = fma(fp_c6.data[94].z, fp_c3.data[2].z, fma(fp_c6.data[94].x, fp_c3.data[2].x, fp_c6.data[94].y * fp_c3.data[2].y));
    temp_1181 = fma(min(fma(in_attr14.z, 0.032271646, fma(in_attr14.x, 0.0843181387, in_attr14.y * 0.165476814)) * (1.0 / uintBitsToFloat(fp_s2.data[35])), 1.0) + -1.0, fp_c6.data[68].x, 1.0);
    temp_1182 = clamp((temp_1174 + max(0.0, (-(temp_1168)) + (-(fp_c6.data[95].y)))) * (1.0 / (-(temp_1168))), 0.0, 1.0);
    temp_1183 = temp_1171;
    if (!(0.0 != fp_c6.data[101].z))
    {
        temp_1184 = log2(abs((-(clamp(fma(sqrt(temp_43), fp_c6.data[100].x, (-(fp_c6.data[100].y))), 0.0, 1.0))) + 1.0));
        temp_1185 = clamp(fma(fma(temp_46, temp_1180, fma(temp_45, temp_1178, temp_44 * temp_1179)), -0.5, 0.5), 0.0, 1.0);
        temp_1186 = texture(fp_t_tcb_2A, vec2(fma(sqrt((-(temp_1185)) + 1.0) * 0.636619747, (-(fma(temp_1185, fma(temp_1185, fma(temp_1185, -0.0187292993, 0.0742609948), -0.212114394), 1.57072878))), 1.0), fma(fma(exp2(temp_1184 * fp_c6.data[102].y), (-(fp_c6.data[102].w)) + 1.0, fp_c6.data[102].w), 0.5, 0.5))).xyz;
        temp_1187 = clamp(((-(exp2(temp_1184 * fp_c6.data[102].x))) + 1.0) * fp_c6.data[102].z, 0.0, 1.0);
        temp_1188 = clamp(((-(exp2(log2(abs((-(clamp(fma(sqrt(temp_43), fp_c6.data[101].x, (-(fp_c6.data[101].y))), 0.0, 1.0))) + 1.0)) * fp_c6.data[103].x))) + 1.0) * fma((-(exp2(log2(abs(clamp(0.0 + (-(temp_44)), 0.0, 1.0))) * fp_c6.data[103].z))), fp_c6.data[103].w, 1.0) * fp_c6.data[104].w, 0.0, 1.0);
        temp_1189 = (-(temp_1188)) + 1.0;
        temp_1190 = temp_1187 * temp_1189;
        temp_1191 = fma(temp_1186.x, temp_1190, temp_1188 * fp_c6.data[104].x);
        temp_1192 = fma(temp_1186.y, temp_1190, temp_1188 * fp_c6.data[104].y);
        temp_1193 = fma(temp_1186.z, temp_1190, temp_1188 * fp_c6.data[104].z);
        temp_1194 = temp_1182 * fma((-((-(temp_1187)) + 1.0)), temp_1189, 1.0);
    }
    else
    {
        temp_1195 = fma((-(temp_1179)) + (-(fp_c3.data[1].y)), fp_c6.data[100].z, temp_1179);
        temp_1196 = fma((-(temp_1178)) + (-(fp_c3.data[0].y)), fp_c6.data[100].z, temp_1178);
        temp_1197 = fma((-(temp_1180)) + (-(fp_c3.data[2].y)), fp_c6.data[100].z, temp_1180);
        temp_1198 = inversesqrt(fma(temp_1197, temp_1197, fma(temp_1196, temp_1196, temp_1195 * temp_1195)));
        temp_1199 = fma(temp_46, temp_1197 * temp_1198, fma(temp_45, temp_1196 * temp_1198, temp_44 * (temp_1195 * temp_1198)));
        temp_1200 = clamp(fma(temp_1199, -0.5, 0.5), 0.0, 1.0);
        temp_1201 = texture(fp_t_tcb_2A, vec2(fma(sqrt((-(temp_1200)) + 1.0) * 0.636619747, (-(fma(temp_1200, fma(temp_1200, fma(temp_1200, -0.0187292993, 0.0742609948), -0.212114394), 1.57072878))), 1.0), fma(exp2(log2(abs(fma(clamp(0.0 + temp_231, 0.0, 1.0), 0.5, 0.5))) * fp_c6.data[102].y), 0.5, 0.5))).xyz;
        temp_1202 = 1.0 / fp_c6.data[100].x;
        temp_1203 = (1.0 + fp_c6.data[100].y) * temp_1202;
        temp_1204 = temp_1203 * exp2(exp2(log2(abs(1.0 / max(fp_c6.data[102].x, 0.100000001) * 30.0)) * 0.5) * log2(abs(max(0.0, fma((-(temp_1202)), fp_c6.data[100].y, sqrt(temp_43))) * (1.0 / temp_1203)))) * fma(fma(temp_1199, 0.5, 0.5), -1.0 + fp_c6.data[100].w, 1.0) * (fp_c6.data[102].z * 1.17647052);
        temp_1205 = exp2(temp_1204 * -0.000216404267);
        temp_1206 = temp_1182 * clamp(((-(exp2(log2(abs((-(clamp(fma(sqrt(temp_43), fp_c6.data[101].x, (-(fp_c6.data[101].y))), 0.0, 1.0))) + 1.0)) * fp_c6.data[103].x))) + 1.0) * fma((-(exp2(log2(abs(clamp(0.0 + (-(temp_44)), 0.0, 1.0))) * fp_c6.data[103].z))), fp_c6.data[103].w, 1.0) * fp_c6.data[104].w, 0.0, 1.0);
        temp_1207 = ((-(exp2(temp_1182 * (temp_1204 * -0.000150000007) * 1.44269502))) + 1.0) * 1.33333325;
        temp_1208 = 1.0 / min(max((-(temp_1205)) + 1.0, 9.99999975E-05), 1.0);
        temp_1209 = temp_1208 * temp_1207;
        temp_1210 = temp_1201.y * temp_1209;
        temp_1211 = temp_1201.x * temp_1209;
        temp_1212 = temp_1201.z * temp_1207 * temp_1208;
        temp_1213 = fma(temp_1206, (-(temp_1210)) + fp_c6.data[104].y, temp_1210);
        temp_1214 = fma(temp_1206, (-(temp_1211)) + fp_c6.data[104].x, temp_1211);
        temp_1215 = fma(temp_1206, (-(temp_1212)) + fp_c6.data[104].z, temp_1212);
        temp_1216 = fma(temp_1215, 0.114478, fma(temp_1214, 0.298911989, temp_1213 * 0.586610973));
        temp_1217 = temp_1205;
        temp_1218 = temp_1214;
        temp_1219 = temp_1213;
        temp_1220 = temp_1215;
        temp_1194 = fma((-(temp_1205)), (-(temp_1206)) + 1.0, 1.0);
        if (!(!(temp_1216 > 5.0)))
        {
            temp_1221 = temp_1216 + -5.0;
            temp_1222 = abs(temp_1221) > 1.0;
            if (!temp_1222)
            {
                temp_1217 = -0.0 + abs(temp_1221);
            }
            temp_1223 = temp_1217;
            temp_1224 = temp_1223;
            temp_1225 = temp_1223;
            if (temp_1222)
            {
                temp_1224 = 1.0 / abs(temp_1221);
            }
            temp_1226 = temp_1224;
            if (temp_1222)
            {
                temp_1225 = temp_1226;
            }
            temp_1227 = temp_1225;
            temp_1228 = temp_1227 * temp_1227;
            temp_1229 = fma(temp_1228 * fma(temp_1228, fma(temp_1228, -0.823362947, -5.67486715), -6.5655551) * temp_1227, 1.0 / fma(temp_1228, fma(temp_1228, temp_1228 + 11.3353882, 28.8424683), 19.6966705), temp_1227);
            temp_1230 = floatBitsToInt(temp_1229);
            if (temp_1222)
            {
                temp_1230 = floatBitsToInt((-(temp_1229)) + 1.57079637);
            }
            temp_1231 = temp_1230;
            temp_1232 = intBitsToFloat(temp_1231);
            if (!(!(abs(temp_1221) <= intBitsToFloat(0x7F800000))))
            {
                temp_1232 = intBitsToFloat(floatBitsToInt(temp_1221) & 0x80000000 | temp_1231);
            }
            temp_1233 = temp_1232;
            temp_1234 = (temp_1233 + 5.0) * (1.0 / temp_1216);
            temp_1218 = temp_1214 * temp_1234;
            temp_1219 = temp_1213 * temp_1234;
            temp_1220 = temp_1215 * temp_1234;
        }
        temp_1235 = temp_1218;
        temp_1236 = temp_1219;
        temp_1237 = temp_1220;
        temp_1191 = temp_1235;
        temp_1192 = temp_1236;
        temp_1193 = temp_1237;
    }
    temp_1238 = temp_1191;
    temp_1239 = temp_1192;
    temp_1240 = temp_1193;
    temp_1241 = temp_1194;
    temp_1242 = clamp(0.0 + temp_1172, 0.0, 1.0) * fp_c6.data[96].y;
    temp_1243 = fma(fp_c4.data[4].z, fp_c3.data[2].z, fma(fp_c4.data[4].x, fp_c3.data[2].x, fp_c4.data[4].y * fp_c3.data[2].y)) + fp_c3.data[2].w + fma(in_attr3.z, fp_c3.data[2].z, fma(in_attr3.x, fp_c3.data[2].x, in_attr3.y * fp_c3.data[2].y));
    temp_1244 = clamp(0.0 + temp_1171, 0.0, 1.0) * fp_c6.data[96].x;
    temp_1245 = exp2(log2(abs(((-(temp_1167)) + log2(min(max((-(temp_1243)), fp_c6.data[95].x), fp_c6.data[95].y))) * 0.693147182 * temp_1170)) * temp_1169) * fp_c6.data[96].z;
    temp_1246 = texture(fp_t_tcb_16, vec3(temp_1244, temp_1242, temp_1245)).xyz;
    temp_1247 = texture(fp_t_tcb_14, vec3(temp_1244, temp_1242, temp_1245)).xyz;
    temp_1248 = texture(fp_t_tcb_1E, vec2(temp_1171, temp_1172)).xyzw;
    temp_1249 = temp_1248.w;
    temp_1250 = temp_802 * temp_792 * fp_c7.data[2].y;
    temp_1251 = temp_61 != 0.0;
    temp_1252 = fma(temp_803, (-(temp_1177)) + clamp(fma(temp_809, fma(temp_809, 0.193900004, fma(temp_1176, 1.40400004, -0.522800028)), fma(temp_1176, fma(temp_1176, fma(temp_1176, 2.66100001, -3.60299993), 1.699), 0.604499996)), 0.0, 1.0), temp_804 * temp_1177) * (exp2(log2(abs(temp_1175.w)) * fp_c3.data[64].y) * fp_c3.data[64].x);
    temp_1253 = temp_1175.y * temp_1252;
    temp_1254 = clamp(temp_1243 * (-(1.0 / fp_c6.data[95].x)), 0.0, 1.0);
    temp_1255 = fma(fma(temp_206, temp_168 * fp_c5.data[8].x, temp_227), fp_c5.data[26].z, fma(temp_1181, temp_1175.x * temp_1252 * temp_1250, temp_1164));
    temp_1256 = fma(fma(temp_206, temp_207, temp_227), fp_c5.data[26].z, fma(temp_1181, temp_1253 * temp_1250, temp_1165));
    temp_1257 = fma(fma(temp_206, temp_229, temp_227), fp_c5.data[26].z, fma(temp_1181, temp_1175.z * temp_1252 * temp_1250, temp_1166));
    temp_1258 = fma((-(temp_1255)) + temp_1238, temp_1241, temp_1255);
    temp_1259 = fma((-(temp_1256)) + temp_1239, temp_1241, temp_1256);
    temp_1260 = fma((-(temp_1257)) + temp_1240, temp_1241, temp_1257);
    temp_1261 = temp_1253;
    if (!temp_1251)
    {
        temp_1262 = fma(temp_1258, 0.298911989, temp_1259 * 0.586610973);
        temp_1183 = fma(temp_1260, 0.114478, temp_1262);
        temp_1261 = temp_1262;
    }
    temp_1263 = temp_1183;
    temp_1264 = temp_1261;
    temp_1265 = temp_1264;
    if (temp_1251)
    {
        temp_1265 = 1.0;
    }
    temp_1266 = temp_1265;
    temp_1267 = temp_1266;
    if (!temp_1251)
    {
        temp_1267 = (-(clamp(temp_1263 * 0.100000001, 0.0, 1.0))) + 1.0;
    }
    temp_1268 = temp_1267;
    out_attr0.x = fma(fma((-(temp_1258)) + fma(temp_1258, exp2((-(temp_1246.x * temp_1254))), temp_1247.x * temp_1254), temp_1268, temp_1258), temp_1249, temp_1248.x);
    out_attr0.y = fma(fma((-(temp_1259)) + fma(temp_1259, exp2((-(temp_1246.y * temp_1254))), temp_1247.y * temp_1254), temp_1268, temp_1259), temp_1249, temp_1248.y);
    out_attr0.z = fma(fma((-(temp_1260)) + fma(temp_1260, exp2((-(temp_1246.z * temp_1254))), temp_1247.z * temp_1254), temp_1268, temp_1260), temp_1249, temp_1248.z);
    out_attr0.w = fp_c5.data[26].w * fp_c4.data[6].x;
    return;
}
