// Replacement for Zelda's pixel shader e2b06379ef23b1e7, one of the Model shaders with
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
    precise vec2 temp_14;
    precise float temp_15;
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
    bool temp_72;
    precise float temp_73;
    bool temp_74;
    int temp_75;
    int temp_76;
    bool temp_77;
    precise float temp_78;
    precise float temp_79;
    bool temp_80;
    int temp_81;
    int temp_82;
    int temp_83;
    bool temp_84;
    int temp_85;
    precise float temp_86;
    bool temp_87;
    int temp_88;
    precise float temp_89;
    precise float temp_90;
    precise float temp_91;
    precise float temp_92;
    precise float temp_93;
    precise float temp_94;
    precise float temp_95;
    int temp_96;
    int temp_97;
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
    int temp_117;
    int temp_118;
    precise float temp_119;
    int temp_120;
    int temp_121;
    precise float temp_122;
    precise float temp_123;
    precise float temp_124;
    precise float temp_125;
    precise float temp_126;
    precise float temp_127;
    int temp_128;
    int temp_129;
    int temp_130;
    int temp_131;
    precise float temp_132;
    precise float temp_133;
    int temp_134;
    int temp_135;
    precise float temp_136;
    precise float temp_137;
    int temp_138;
    int temp_139;
    precise float temp_140;
    precise float temp_141;
    precise float temp_142;
    precise vec3 temp_143;
    precise float temp_144;
    precise float temp_145;
    precise vec3 temp_146;
    precise float temp_147;
    precise float temp_148;
    precise float temp_149;
    precise float temp_150;
    precise float temp_151;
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
    bool temp_201;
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
    int temp_222;
    int temp_223;
    int temp_224;
    int temp_225;
    int temp_226;
    int temp_227;
    int temp_228;
    int temp_229;
    precise float temp_230;
    int temp_231;
    int temp_232;
    precise float temp_233;
    precise float temp_234;
    bool temp_235;
    precise float temp_236;
    precise float temp_237;
    precise float temp_238;
    precise float temp_239;
    precise float temp_240;
    precise float temp_241;
    precise float temp_242;
    precise float temp_243;
    int temp_244;
    precise float temp_245;
    precise float temp_246;
    precise float temp_247;
    precise float temp_248;
    int temp_249;
    int temp_250;
    int temp_251;
    int temp_252;
    int temp_253;
    precise float temp_254;
    int temp_255;
    int temp_256;
    precise float temp_257;
    precise float temp_258;
    precise float temp_259;
    int temp_260;
    precise float temp_261;
    int temp_262;
    int temp_263;
    bool temp_264;
    bool temp_265;
    bool temp_266;
    precise float temp_267;
    bool temp_268;
    precise float temp_269;
    precise float temp_270;
    precise float temp_271;
    precise float temp_272;
    precise float temp_273;
    int temp_274;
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
    bool temp_293;
    precise float temp_294;
    precise float temp_295;
    precise float temp_296;
    int temp_297;
    precise float temp_298;
    int temp_299;
    precise float temp_300;
    int temp_301;
    int temp_302;
    bool temp_303;
    bool temp_304;
    bool temp_305;
    bool temp_306;
    precise float temp_307;
    precise float temp_308;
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
    int temp_323;
    precise float temp_324;
    precise float temp_325;
    bool temp_326;
    precise float temp_327;
    bool temp_328;
    precise float temp_329;
    precise float temp_330;
    bool temp_331;
    precise float temp_332;
    precise float temp_333;
    precise float temp_334;
    int temp_335;
    bool temp_336;
    bool temp_337;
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
    int temp_353;
    int temp_354;
    int temp_355;
    bool temp_356;
    precise float temp_357;
    int temp_358;
    precise float temp_359;
    int temp_360;
    int temp_361;
    int temp_362;
    int temp_363;
    int temp_364;
    int temp_365;
    int temp_366;
    bool temp_367;
    int temp_368;
    precise float temp_369;
    int temp_370;
    bool temp_371;
    precise float temp_372;
    int temp_373;
    int temp_374;
    int temp_375;
    int temp_376;
    int temp_377;
    int temp_378;
    int temp_379;
    bool temp_380;
    int temp_381;
    int temp_382;
    precise float temp_383;
    int temp_384;
    int temp_385;
    int temp_386;
    int temp_387;
    precise float temp_388;
    int temp_389;
    int temp_390;
    int temp_391;
    int temp_392;
    precise float temp_393;
    precise float temp_394;
    int temp_395;
    precise float temp_396;
    bool temp_397;
    precise float temp_398;
    precise float temp_399;
    precise float temp_400;
    int temp_401;
    int temp_402;
    int temp_403;
    int temp_404;
    precise float temp_405;
    int temp_406;
    precise float temp_407;
    int temp_408;
    precise float temp_409;
    int temp_410;
    int temp_411;
    int temp_412;
    int temp_413;
    int temp_414;
    int temp_415;
    int temp_416;
    int temp_417;
    bool temp_418;
    int temp_419;
    int temp_420;
    int temp_421;
    int temp_422;
    int temp_423;
    precise float temp_424;
    int temp_425;
    int temp_426;
    int temp_427;
    precise float temp_428;
    int temp_429;
    precise float temp_430;
    int temp_431;
    int temp_432;
    precise float temp_433;
    precise float temp_434;
    precise float temp_435;
    int temp_436;
    int temp_437;
    bool temp_438;
    int temp_439;
    int temp_440;
    int temp_441;
    precise float temp_442;
    int temp_443;
    int temp_444;
    int temp_445;
    int temp_446;
    int temp_447;
    int temp_448;
    precise float temp_449;
    int temp_450;
    precise float temp_451;
    int temp_452;
    precise float temp_453;
    precise float temp_454;
    int temp_455;
    int temp_456;
    int temp_457;
    int temp_458;
    int temp_459;
    int temp_460;
    int temp_461;
    bool temp_462;
    int temp_463;
    int temp_464;
    int temp_465;
    int temp_466;
    int temp_467;
    precise float temp_468;
    int temp_469;
    int temp_470;
    precise float temp_471;
    precise float temp_472;
    int temp_473;
    int temp_474;
    int temp_475;
    precise float temp_476;
    int temp_477;
    precise float temp_478;
    precise float temp_479;
    precise float temp_480;
    precise float temp_481;
    precise float temp_482;
    precise float temp_483;
    precise float temp_484;
    precise float temp_485;
    int temp_486;
    int temp_487;
    int temp_488;
    int temp_489;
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
    bool temp_500;
    bool temp_501;
    int temp_502;
    bool temp_503;
    bool temp_504;
    precise float temp_505;
    precise float temp_506;
    int temp_507;
    int temp_508;
    int temp_509;
    int temp_510;
    bool temp_511;
    int temp_512;
    int temp_513;
    int temp_514;
    int temp_515;
    bool temp_516;
    bool temp_517;
    uint temp_518;
    precise float temp_519;
    uint temp_520;
    precise float temp_521;
    bool temp_522;
    bool temp_523;
    precise float temp_524;
    bool temp_525;
    precise float temp_526;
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
    int temp_544;
    int temp_545;
    int temp_546;
    int temp_547;
    int temp_548;
    int temp_549;
    int temp_550;
    bool temp_551;
    bool temp_552;
    precise float temp_553;
    bool temp_554;
    bool temp_555;
    bool temp_556;
    precise float temp_557;
    precise float temp_558;
    uint temp_559;
    precise float temp_560;
    bool temp_561;
    bool temp_562;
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
    precise float temp_576;
    precise float temp_577;
    precise float temp_578;
    precise float temp_579;
    precise float temp_580;
    precise float temp_581;
    precise float temp_582;
    precise float temp_583;
    precise float temp_584;
    bool temp_585;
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
    int temp_612;
    int temp_613;
    int temp_614;
    int temp_615;
    int temp_616;
    int temp_617;
    int temp_618;
    int temp_619;
    int temp_620;
    precise float temp_621;
    precise float temp_622;
    int temp_623;
    precise float temp_624;
    int temp_625;
    int temp_626;
    int temp_627;
    int temp_628;
    int temp_629;
    int temp_630;
    int temp_631;
    int temp_632;
    int temp_633;
    int temp_634;
    bool temp_635;
    precise float temp_636;
    precise float temp_637;
    precise float temp_638;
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
    bool temp_650;
    bool temp_651;
    precise float temp_652;
    uint temp_653;
    precise float temp_654;
    bool temp_655;
    bool temp_656;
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
    bool temp_678;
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
    bool temp_707;
    int temp_708;
    int temp_709;
    int temp_710;
    int temp_711;
    int temp_712;
    int temp_713;
    int temp_714;
    bool temp_715;
    int temp_716;
    int temp_717;
    int temp_718;
    int temp_719;
    int temp_720;
    precise float temp_721;
    int temp_722;
    precise float temp_723;
    int temp_724;
    int temp_725;
    int temp_726;
    int temp_727;
    int temp_728;
    int temp_729;
    int temp_730;
    bool temp_731;
    int temp_732;
    int temp_733;
    int temp_734;
    int temp_735;
    int temp_736;
    precise float temp_737;
    int temp_738;
    precise float temp_739;
    bool temp_740;
    int temp_741;
    int temp_742;
    int temp_743;
    precise float temp_744;
    int temp_745;
    int temp_746;
    int temp_747;
    int temp_748;
    int temp_749;
    int temp_750;
    int temp_751;
    bool temp_752;
    int temp_753;
    int temp_754;
    int temp_755;
    int temp_756;
    int temp_757;
    precise float temp_758;
    int temp_759;
    int temp_760;
    int temp_761;
    precise float temp_762;
    int temp_763;
    bool temp_764;
    precise float temp_765;
    precise float temp_766;
    int temp_767;
    int temp_768;
    int temp_769;
    int temp_770;
    precise float temp_771;
    precise float temp_772;
    int temp_773;
    int temp_774;
    int temp_775;
    int temp_776;
    precise float temp_777;
    precise float temp_778;
    precise float temp_779;
    precise float temp_780;
    int temp_781;
    precise float temp_782;
    precise float temp_783;
    precise float temp_784;
    precise float temp_785;
    int temp_786;
    precise float temp_787;
    bool temp_788;
    precise float temp_789;
    precise float temp_790;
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
    int temp_850;
    bool temp_851;
    precise float temp_852;
    int temp_853;
    precise float temp_854;
    precise float temp_855;
    precise float temp_856;
    precise float temp_857;
    int temp_858;
    int temp_859;
    int temp_860;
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
    int temp_872;
    precise float temp_873;
    precise float temp_874;
    precise float temp_875;
    precise float temp_876;
    precise float temp_877;
    precise float temp_878;
    precise float temp_879;
    precise float temp_880;
    precise float temp_881;
    precise float temp_882;
    int temp_883;
    precise float temp_884;
    precise float temp_885;
    precise float temp_886;
    int temp_887;
    int temp_888;
    precise float temp_889;
    precise float temp_890;
    bool temp_891;
    precise float temp_892;
    precise float temp_893;
    precise float temp_894;
    precise float temp_895;
    int temp_896;
    precise float temp_897;
    int temp_898;
    int temp_899;
    int temp_900;
    int temp_901;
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
    precise float temp_951;
    precise float temp_952;
    precise float temp_953;
    bool temp_954;
    precise float temp_955;
    precise float temp_956;
    precise float temp_957;
    precise float temp_958;
    precise float temp_959;
    precise float temp_960;
    precise float temp_961;
    precise float temp_962;
    int temp_963;
    precise float temp_964;
    precise float temp_965;
    precise float temp_966;
    precise float temp_967;
    bool temp_968;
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
    precise float temp_984;
    precise float temp_985;
    precise float temp_986;
    int temp_987;
    precise float temp_988;
    bool temp_989;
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
    precise float temp_1038;
    precise float temp_1039;
    precise float temp_1040;
    precise float temp_1041;
    precise float temp_1042;
    int temp_1043;
    uint temp_1044;
    precise float temp_1045;
    bool temp_1046;
    bool temp_1047;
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
    precise float temp_1101;
    precise float temp_1102;
    precise float temp_1103;
    precise float temp_1104;
    precise float temp_1105;
    precise float temp_1106;
    int temp_1107;
    int temp_1108;
    int temp_1109;
    precise float temp_1110;
    int temp_1111;
    int temp_1112;
    precise float temp_1113;
    int temp_1114;
    int temp_1115;
    precise float temp_1116;
    int temp_1117;
    precise float temp_1118;
    int temp_1119;
    precise float temp_1120;
    precise float temp_1121;
    precise float temp_1122;
    precise float temp_1123;
    precise float temp_1124;
    int temp_1125;
    int temp_1126;
    int temp_1127;
    int temp_1128;
    precise float temp_1129;
    precise float temp_1130;
    precise float temp_1131;
    precise float temp_1132;
    int temp_1133;
    precise float temp_1134;
    precise float temp_1135;
    int temp_1136;
    int temp_1137;
    precise float temp_1138;
    precise float temp_1139;
    precise float temp_1140;
    int temp_1141;
    int temp_1142;
    bool temp_1143;
    precise float temp_1144;
    precise float temp_1145;
    precise float temp_1146;
    precise float temp_1147;
    precise float temp_1148;
    precise float temp_1149;
    precise float temp_1150;
    precise float temp_1151;
    precise float temp_1152;
    precise float temp_1153;
    precise float temp_1154;
    precise vec4 temp_1155;
    precise float temp_1156;
    precise float temp_1157;
    precise float temp_1158;
    precise float temp_1159;
    precise float temp_1160;
    precise float temp_1161;
    precise float temp_1162;
    precise float temp_1163;
    precise float temp_1164;
    precise vec3 temp_1165;
    precise float temp_1166;
    precise float temp_1167;
    precise float temp_1168;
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
    precise vec3 temp_1180;
    precise float temp_1181;
    precise float temp_1182;
    precise float temp_1183;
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
    precise float temp_1199;
    precise float temp_1200;
    bool temp_1201;
    precise float temp_1202;
    precise float temp_1203;
    precise float temp_1204;
    precise float temp_1205;
    precise float temp_1206;
    precise float temp_1207;
    precise float temp_1208;
    int temp_1209;
    int temp_1210;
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
    precise float temp_1222;
    precise float temp_1223;
    precise float temp_1224;
    precise vec3 temp_1225;
    precise float temp_1226;
    precise vec3 temp_1227;
    precise vec4 temp_1228;
    precise float temp_1229;
    precise float temp_1230;
    bool temp_1231;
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
    precise float temp_1246;
    precise float temp_1247;
    precise float temp_1248;
    precise float temp_1249;
    precise float temp_1250;
    temp_1143 = false;
    temp_1047 = false;
    temp_1046 = false;
    temp_764 = false;
    temp_650 = false;
    temp_635 = false;
    temp_656 = false;
    temp_655 = false;
    temp_562 = false;
    temp_561 = false;
    temp_9 = in_attr3.x;
    temp_10 = in_attr3.z;
    temp_11 = gl_FragCoord.x * fp_c3.data[18].z;
    temp_12 = gl_FragCoord.y * fp_c3.data[18].w;
    temp_13 = texture(fp_t_tcb_8, vec2(in_attr6.x, fma(fp_c3.data[20].y, fp_c5.data[19].x, in_attr6.y))).xy;
    temp_14 = texture(fp_t_tcb_8, vec2(in_attr7.x, fma(fp_c3.data[20].y, fp_c5.data[19].x, in_attr7.y))).xy;
    temp_15 = temp_9 + fp_c4.data[4].x;
    temp_16 = temp_10 + fp_c4.data[4].z;
    temp_17 = texture(fp_t_tcb_10, vec2(fma(temp_15, fp_c6.data[41].z, (-(fp_c6.data[41].x))), fma(temp_16, fp_c6.data[41].w, (-(fp_c6.data[41].y))))).yz;
    temp_18 = texture(fp_t_tcb_E, vec2(temp_11, temp_12)).xyzw;
    temp_19 = temp_18.x;
    temp_20 = temp_18.w;
    temp_21 = in_attr3.y;
    temp_22 = fma(fp_c4.data[4].z, fp_c3.data[1].z, fma(fp_c4.data[4].x, fp_c3.data[1].x, fp_c4.data[4].y * fp_c3.data[1].y)) + fp_c3.data[1].w + fma(temp_10, fp_c3.data[1].z, fma(temp_9, fp_c3.data[1].x, temp_21 * fp_c3.data[1].y));
    temp_23 = fma(fp_c4.data[4].z, fp_c3.data[2].z, fma(fp_c4.data[4].x, fp_c3.data[2].x, fp_c4.data[4].y * fp_c3.data[2].y)) + fp_c3.data[2].w + fma(temp_10, fp_c3.data[2].z, fma(temp_9, fp_c3.data[2].x, temp_21 * fp_c3.data[2].y));
    temp_24 = fma(fp_c4.data[4].z, fp_c3.data[0].z, fma(fp_c4.data[4].x, fp_c3.data[0].x, fp_c4.data[4].y * fp_c3.data[0].y)) + fp_c3.data[0].w + fma(temp_10, fp_c3.data[0].z, fma(temp_9, fp_c3.data[0].x, temp_21 * fp_c3.data[0].y));
    temp_25 = fma(temp_23, temp_23, fma(temp_24, temp_24, temp_22 * temp_22));
    temp_26 = temp_22 * inversesqrt(temp_25);
    temp_27 = temp_24 * inversesqrt(temp_25);
    temp_28 = temp_23 * inversesqrt(temp_25);
    temp_29 = clamp(fma(clamp(fma(in_attr2.z, temp_28, fma(in_attr2.x, temp_27, in_attr2.y * temp_26)) + 1.0, 0.0, 1.0), 2.50000024, -1.50000024), 0.0, 1.0);
    temp_30 = fma(clamp(sqrt(temp_25) * 0.25, 0.0, 1.0), -0.850000024, 0.850000024);
    temp_31 = clamp(fma(sqrt(temp_25), 0.00999999978, -0.5), 0.0, 1.0);
    temp_32 = fma((-(temp_29)), temp_29, 1.0);
    temp_33 = fma(min(temp_32, fma((-(temp_31)), temp_31, 1.0)), 0.899999976, 0.100000001);
    temp_34 = fma((-(temp_30)), temp_30, 1.0) * fp_c5.data[18].x * (-(1.0 / (temp_23 * fp_c3.data[17].y)));
    temp_35 = temp_33 * min(max(fma(temp_32, fma(temp_13.x, 2.0, -1.0), fma(temp_14.x, 2.0, -1.0)), -1.0), 1.0);
    temp_36 = temp_33 * min(max(fma(temp_32, fma(temp_13.y, 2.0, -1.0), fma(temp_14.y, 2.0, -1.0)), -1.0), 1.0);
    temp_37 = temp_35 * temp_34;
    temp_38 = temp_36 * temp_34;
    temp_39 = textureGather(fp_t_tcb_2E, vec2(temp_11 + temp_37, temp_12 + temp_38), 0).xyzw;
    temp_40 = temp_21 + fp_c4.data[4].y;
    temp_41 = in_attr5.x;
    temp_42 = in_attr5.z;
    temp_43 = in_attr5.y;
    temp_44 = clamp(((-(temp_40 + -0.200000003)) + fp_c3.data[12].w) * 2.5, 0.0, 1.0);
    temp_45 = fma(temp_35, 1.00393701, -0.003937006);
    temp_46 = fma(temp_36, 1.00393701, -0.003937006);
    temp_47 = fma(fma(temp_44, -2.0, 3.0) * (temp_44 * temp_44), 0.399999976, 0.600000024);
    temp_48 = temp_17.y * temp_47;
    temp_49 = temp_17.x * temp_47;
    temp_50 = sqrt(clamp((-(fma(temp_49, temp_49, temp_48 * temp_48))) + 1.0, 0.0, 1.0));
    temp_51 = fma(temp_48, fp_c3.data[0].z, fma(temp_49, fp_c3.data[0].x, temp_50 * fp_c3.data[0].y));
    temp_52 = fma(temp_48, fp_c3.data[2].z, fma(temp_49, fp_c3.data[2].x, temp_50 * fp_c3.data[2].y));
    temp_53 = sqrt(clamp((-(fma(temp_45, temp_45, temp_46 * temp_46))) + 1.0, 0.0, 1.0));
    temp_54 = fma(temp_48, fp_c3.data[1].z, fma(temp_49, fp_c3.data[1].x, temp_50 * fp_c3.data[1].y));
    temp_55 = in_attr4.x * temp_46;
    temp_56 = fma(temp_54, temp_53, fma(temp_43, temp_45, temp_55 * fma(temp_41, temp_52, (-(temp_42 * temp_51)))));
    temp_57 = fma(temp_51, temp_53, fma(temp_41, temp_45, temp_55 * fma(temp_42, temp_54, (-(temp_43 * temp_52)))));
    temp_58 = fma(temp_52, temp_53, fma(temp_42, temp_45, temp_55 * fma(temp_43, temp_51, (-(temp_41 * temp_54)))));
    temp_59 = inversesqrt(fma(temp_58, temp_58, fma(temp_57, temp_57, temp_56 * temp_56)));
    temp_60 = temp_56 * temp_59;
    temp_61 = temp_57 * temp_59;
    temp_62 = temp_58 * temp_59;
    temp_63 = fma(temp_28, temp_62, fma(temp_27, temp_61, temp_26 * temp_60));
    temp_64 = temp_63 + temp_63;
    temp_65 = fma(temp_60, (-(temp_64)), temp_26);
    temp_66 = fma(temp_61, (-(temp_64)), temp_27);
    temp_67 = fma(temp_62, (-(temp_64)), temp_28);
    temp_68 = max(temp_19, fp_c3.data[14].x);
    temp_69 = fma(temp_67, fp_c3.data[11].z, fma(temp_66, fp_c3.data[11].x, temp_65 * fp_c3.data[11].y));
    temp_70 = (-(temp_40)) + (temp_18.z + fp_c3.data[12].w);
    temp_71 = fma(temp_67, fp_c3.data[13].z, fma(temp_66, fp_c3.data[13].x, temp_65 * fp_c3.data[13].y));
    temp_72 = temp_69 != 0.0;
    temp_73 = min((-(temp_23)), temp_18.y) > temp_68 ? temp_70 : 0.0;
    temp_74 = temp_73 > 0.0;
    temp_75 = floatBitsToInt(temp_68);
    temp_76 = floatBitsToInt(temp_70);
    temp_77 = (undef != 0);
    temp_78 = temp_58;
    temp_79 = temp_20;
    if (!temp_72)
    {
        temp_80 = !(temp_71 < 0.0);
        temp_81 = temp_80 ? 0 : 1;
        temp_75 = temp_81;
        temp_76 = ~temp_81 + 1 + 1;
        temp_77 = temp_80;
    }
    temp_82 = temp_75;
    temp_83 = temp_76;
    temp_84 = temp_77;
    temp_85 = temp_83;
    temp_86 = intBitsToFloat(temp_82);
    temp_87 = temp_84;
    if (!(temp_71 > 0.0 || temp_72))
    {
        temp_85 = ~temp_82 + 1;
    }
    temp_88 = temp_85;
    temp_89 = intBitsToFloat(temp_88);
    if (!temp_74)
    {
        temp_86 = fp_c6.data[5].x;
    }
    temp_90 = temp_86;
    temp_91 = temp_90;
    if (!temp_74)
    {
        temp_78 = fp_c6.data[5].y;
        temp_89 = fp_c6.data[5].z;
    }
    temp_92 = temp_78;
    temp_93 = temp_89;
    temp_94 = temp_92;
    temp_95 = temp_93;
    if (!(!temp_74))
    {
        temp_96 = int(trunc(min(max(0.0, temp_20), 4.5999999)));
        temp_97 = temp_96 << 5;
        temp_98 = temp_73 * (1.0 / (-(fp_c6.data[23].y))) * fp_c6.data[(int(uint(temp_97) >> 4)) + 46].x;
        temp_79 = intBitsToFloat(temp_96);
        temp_91 = exp2(temp_98 * (-(fp_c6.data[(int(uint(temp_97) >> 4)) + 45].x))) * fp_c6.data[5].x;
        temp_94 = exp2(temp_98 * (-(fp_c6.data[(int(uint(temp_97) >> 4)) + 45].y))) * fp_c6.data[5].y;
        temp_95 = exp2(temp_98 * (-(fp_c6.data[(int(uint(temp_97) >> 4)) + 45].z))) * fp_c6.data[5].z;
    }
    temp_99 = temp_79;
    temp_100 = temp_91;
    temp_101 = temp_94;
    temp_102 = temp_95;
    temp_103 = temp_99;
    if (!temp_72)
    {
        temp_103 = float(temp_88) * 1.57079637;
    }
    temp_104 = temp_103;
    temp_105 = temp_104;
    if (!(!temp_72))
    {
        temp_106 = min(abs(temp_69), abs(temp_71)) * (1.0 / max(abs(temp_69), abs(temp_71)));
        temp_107 = temp_106 * temp_106;
        temp_108 = fma(temp_106, temp_107 * fma(temp_107, fma(temp_107, -0.0464964733, 0.159314215), -0.327622771), temp_106);
        temp_109 = temp_108;
        if (abs(temp_71) > abs(temp_69))
        {
            temp_109 = (-(temp_108)) + 1.57079637;
        }
        temp_110 = temp_109;
        temp_111 = temp_110;
        if (!(!(temp_69 < 0.0)))
        {
            temp_111 = (-(temp_110)) + 3.14159274;
        }
        temp_112 = temp_111;
        temp_105 = !(!(temp_71 < 0.0)) ? (-(temp_112)) : temp_112;
    }
    temp_113 = temp_105;
    temp_114 = fma(temp_113, 0.159154937, 1.0);
    temp_115 = temp_114 + (-(floor(temp_114)));
    temp_116 = clamp((temp_23 + fma(min(min(temp_39.x, temp_39.y), min(temp_39.z, temp_39.w)), fp_c3.data[16].x, fp_c3.data[14].x)) * fp_c5.data[18].y, 0.0, 1.0);
    temp_118 = Shuffle(floatBitsToInt(temp_115), 0, 0x1C03, temp_117);
    temp_119 = fma(temp_113, 0.159154937, 0.5);
    temp_121 = Shuffle(floatBitsToInt(temp_119), 0, 0x1C03, temp_120);
    temp_122 = fma(temp_52, temp_62, fma(temp_51, temp_61, temp_54 * temp_60));
    temp_123 = fma(fma(temp_37, temp_116, temp_11), 0.5, 0.5);
    temp_124 = fma((-(temp_61)), temp_122, temp_51) * 0.300000012;
    temp_125 = fma((-(temp_62)), temp_122, temp_52) * 0.300000012;
    temp_126 = Helper_SwizzleAdd(intBitsToFloat(temp_118), temp_115, 235);
    temp_127 = fma((-(temp_60)), temp_122, temp_54) * 0.300000012;
    temp_129 = Shuffle(floatBitsToInt(temp_126), 1, 0x1C03, temp_128);
    temp_131 = Shuffle(floatBitsToInt(temp_126), 2, 0x1C03, temp_130);
    temp_132 = Helper_SwizzleAdd(intBitsToFloat(temp_121), temp_119, 235);
    temp_133 = temp_40 + fma(temp_125, fp_c3.data[12].z, fma(temp_124, fp_c3.data[12].x, temp_127 * fp_c3.data[12].y));
    temp_135 = Shuffle(floatBitsToInt(temp_132), 1, 0x1C03, temp_134);
    temp_136 = temp_15 + fma(temp_125, fp_c3.data[11].z, fma(temp_124, fp_c3.data[11].x, temp_127 * fp_c3.data[11].y));
    temp_137 = fma(fma(temp_38, temp_116, temp_12), 0.5, 0.5);
    temp_139 = Shuffle(floatBitsToInt(temp_132), 2, 0x1C03, temp_138);
    temp_140 = temp_16 + fma(temp_125, fp_c3.data[13].z, fma(temp_124, fp_c3.data[13].x, temp_127 * fp_c3.data[13].y));
    temp_141 = fma(temp_67, fp_c3.data[12].z, fma(temp_66, fp_c3.data[12].x, temp_65 * fp_c3.data[12].y));
    temp_142 = 1.0 / (fma(temp_140, fp_c3.data[0x31A].z, fma(temp_136, fp_c3.data[0x31A].x, temp_133 * fp_c3.data[0x31A].y)) + fp_c3.data[0x31A].w);
    temp_143 = textureGather(fp_t_tcb_2E, vec2(fma(0.25, fp_c3.data[18].z, temp_11), fma(0.25, fp_c3.data[18].w, temp_12)), 0).xzw;
    temp_144 = texture(fp_t_tcb_A, vec2(!(!(abs(intBitsToFloat(temp_135)) + abs(intBitsToFloat(temp_139)) + -9.99999975E-05 < abs(intBitsToFloat(temp_129)) + abs(intBitsToFloat(temp_131)))) ? temp_119 : 0.0, fma(temp_141, 0.5, 0.5))).x;
    temp_145 = texture(fp_t_tcb_2A, vec2((fma(temp_140, fp_c3.data[0x317].z, fma(temp_136, fp_c3.data[0x317].x, temp_133 * fp_c3.data[0x317].y)) + fp_c3.data[0x317].w) * temp_142, (fma(temp_140, fp_c3.data[0x318].z, fma(temp_136, fp_c3.data[0x318].x, temp_133 * fp_c3.data[0x318].y)) + fp_c3.data[0x318].w) * temp_142)).x;
    temp_146 = texture(fp_t_tcb_2C, vec2(abs(temp_123 + (-(floor(temp_123))) + -0.5) * 2.0, abs(temp_137 + (-(floor(temp_137))) + -0.5) * 2.0)).xyz;
    temp_147 = temp_146.y;
    temp_148 = fma(fp_c3.data[7].z, 0.5, temp_11 + -0.5);
    temp_149 = fp_c3.data[17].x * -2.0;
    temp_150 = clamp(temp_63 + 1.0, 0.0, 1.0);
    temp_151 = fma(fp_c3.data[8].z, -0.5, temp_12 + -0.5);
    temp_152 = fp_c3.data[17].y * 2.0;
    temp_153 = temp_149 * temp_148;
    temp_154 = temp_152 * temp_151;
    temp_155 = clamp(fma(temp_150, 2.50000024, -1.50000024), 0.0, 1.0);
    temp_156 = temp_22 + temp_127;
    temp_157 = in_attr12.x;
    temp_158 = temp_24 + temp_124;
    temp_159 = temp_23 + temp_125;
    temp_160 = temp_157 * fma(clamp(fma(temp_141, 50.0, 0.5), 0.0, 1.0), 0.949999988, 0.0500000007);
    temp_161 = fma(temp_143.z, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_162 = fma(temp_143.y, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_163 = fma(temp_143.x, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_164 = temp_153 * (-(temp_161));
    temp_165 = temp_154 * (-(temp_161));
    temp_166 = temp_161 + (-(temp_162));
    temp_167 = temp_161 + (-(temp_163));
    temp_168 = fma(temp_153, (-(temp_163)), (-(temp_164)));
    temp_169 = fma(temp_149 * (temp_148 + fp_c3.data[18].z), (-(temp_162)), (-(temp_164)));
    temp_170 = fma(temp_154, (-(temp_162)), (-(temp_165)));
    temp_171 = fma(temp_152 * (temp_151 + fp_c3.data[18].w), (-(temp_163)), (-(temp_165)));
    temp_172 = fma(temp_169, temp_167, (-(temp_166 * temp_168)));
    temp_173 = fma(temp_166, temp_171, (-(temp_170 * temp_167)));
    temp_174 = fma(temp_170, temp_168, (-(temp_169 * temp_171)));
    temp_175 = inversesqrt(fma(temp_174, temp_174, fma(temp_173, temp_173, temp_172 * temp_172)));
    temp_176 = temp_172 * temp_175;
    temp_177 = temp_173 * temp_175;
    temp_178 = temp_174 * temp_175;
    temp_179 = fma(temp_62, fp_c3.data[11].z, fma(temp_61, fp_c3.data[11].x, temp_60 * fp_c3.data[11].y));
    temp_180 = fma(temp_62, fp_c3.data[12].z, fma(temp_61, fp_c3.data[12].x, temp_60 * fp_c3.data[12].y));
    temp_181 = fma(temp_178, fp_c3.data[11].z, fma(temp_177, fp_c3.data[11].x, temp_176 * fp_c3.data[11].y)) + (-(temp_179));
    temp_182 = fma(temp_62, fp_c3.data[13].z, fma(temp_61, fp_c3.data[13].x, temp_60 * fp_c3.data[13].y));
    temp_183 = fma(temp_178, fp_c3.data[12].z, fma(temp_177, fp_c3.data[12].x, temp_176 * fp_c3.data[12].y)) + (-(temp_180));
    temp_184 = fma(temp_178, fp_c3.data[13].z, fma(temp_177, fp_c3.data[13].x, temp_176 * fp_c3.data[13].y)) + (-(temp_182));
    temp_185 = temp_150 * temp_150;
    temp_186 = fma(temp_181, fp_c6.data[67].w, temp_179);
    temp_187 = fma(temp_183, fp_c6.data[67].w, temp_180);
    temp_188 = fma(temp_184, fp_c6.data[67].w, temp_182);
    temp_189 = temp_146.x * fp_c5.data[8].x;
    temp_190 = fma((-(temp_23)), fp_c6.data[66].z, 1.0) * fma(exp2(log2(abs(clamp(fma((-(fma(temp_184, fp_c6.data[112].w, temp_182))), fp_c6.data[23].z, fma((-(fma(temp_183, fp_c6.data[112].w, temp_180))), fp_c6.data[23].y, (-(fma(temp_181, fp_c6.data[112].w, temp_179) * fp_c6.data[23].x)))), 0.0, 1.0))) * fp_c6.data[112].z), (-(fp_c6.data[112].x)) + fp_c6.data[112].y, fp_c6.data[112].x);
    temp_191 = temp_160 * fp_c5.data[19].w;
    temp_192 = fma(temp_160 * fma(temp_185 * (temp_150 * temp_185), 0.980000019, 0.0199999996), fp_c5.data[18].z + -1.0, 1.0);
    temp_193 = fma(fma(temp_176 + (-(temp_60)), fp_c6.data[112].w, temp_60), temp_190, temp_22);
    temp_194 = fma(fma(temp_177 + (-(temp_61)), fp_c6.data[112].w, temp_61), temp_190, temp_24);
    temp_195 = fma(exp2(log2(abs(clamp(fma((-(temp_188)), fp_c6.data[23].z, fma((-(temp_187)), fp_c6.data[23].y, (-(temp_186 * fp_c6.data[23].x)))), 0.0, 1.0))) * fp_c6.data[67].z), (-(fp_c6.data[67].x)) + fp_c6.data[67].y, fp_c6.data[67].x);
    temp_196 = fma(fma(temp_178 + (-(temp_62)), fp_c6.data[112].w, temp_62), temp_190, temp_23);
    temp_197 = fma(temp_188, temp_195, temp_16);
    temp_198 = max(0.0, clamp(fma(temp_140, fp_c3.data[0x319].z, fma(temp_136, fp_c3.data[0x319].x, temp_133 * fp_c3.data[0x319].y)) + fp_c3.data[0x319].w, 0.0, 1.0) > temp_145 ? 1.0 : 0.0);
    temp_199 = fma(temp_186, temp_195, temp_15);
    temp_200 = fma(temp_187, temp_195, temp_40);
    temp_201 = temp_198 < 1.0 && 0.0 != fp_c6.data[64].z;
    temp_202 = fma(temp_194, fp_c3.data[0x30E].x, temp_193 * fp_c3.data[0x30E].y);
    temp_203 = fma(temp_196, fp_c3.data[0x304].z, fma(temp_194, fp_c3.data[0x304].x, temp_193 * fp_c3.data[0x304].y));
    temp_204 = fma(temp_196, fp_c3.data[0x305].z, fma(temp_194, fp_c3.data[0x305].x, temp_193 * fp_c3.data[0x305].y));
    temp_205 = fma(temp_196, fp_c3.data[0x306].z, fma(temp_194, fp_c3.data[0x306].x, temp_193 * fp_c3.data[0x306].y));
    temp_206 = fma(temp_196, fp_c3.data[0x307].z, fma(temp_194, fp_c3.data[0x307].x, temp_193 * fp_c3.data[0x307].y));
    temp_207 = fma(temp_196, fp_c3.data[0x308].z, fma(temp_194, fp_c3.data[0x308].x, temp_193 * fp_c3.data[0x308].y));
    temp_208 = fma(temp_196, fp_c3.data[0x30A].z, fma(temp_194, fp_c3.data[0x30A].x, temp_193 * fp_c3.data[0x30A].y));
    temp_209 = fma(temp_196, fp_c3.data[0x30B].z, fma(temp_194, fp_c3.data[0x30B].x, temp_193 * fp_c3.data[0x30B].y));
    temp_210 = fma(temp_196, fp_c3.data[0x30D].z, fma(temp_194, fp_c3.data[0x30D].x, temp_193 * fp_c3.data[0x30D].y));
    temp_211 = fma(temp_196, fp_c3.data[0x30E].z, temp_202);
    temp_212 = fma(temp_196, fp_c3.data[0x30F].z, fma(temp_194, fp_c3.data[0x30F].x, temp_193 * fp_c3.data[0x30F].y));
    temp_213 = temp_157 * (temp_144 * temp_144) * fma((-(temp_155)), temp_155, 1.0) * fp_c5.data[12].x;
    temp_214 = fma(temp_28, fp_c3.data[11].z, fma(temp_27, fp_c3.data[11].x, temp_26 * fp_c3.data[11].y));
    temp_215 = fma(temp_28, fp_c3.data[12].z, fma(temp_27, fp_c3.data[12].x, temp_26 * fp_c3.data[12].y));
    temp_216 = fma(temp_28, fp_c3.data[13].z, fma(temp_27, fp_c3.data[13].x, temp_26 * fp_c3.data[13].y));
    temp_217 = fma(temp_32, -0.0500000007, 0.100000001);
    temp_218 = temp_189;
    temp_219 = temp_213;
    temp_220 = temp_211;
    temp_221 = temp_210;
    temp_222 = floatBitsToInt(temp_208);
    temp_223 = floatBitsToInt(temp_207);
    temp_224 = floatBitsToInt(temp_205);
    temp_225 = floatBitsToInt(temp_204);
    temp_226 = floatBitsToInt(temp_212);
    temp_227 = floatBitsToInt(temp_209);
    temp_228 = floatBitsToInt(temp_206);
    temp_229 = 0x3D4CCCCD;
    temp_230 = temp_147;
    temp_231 = floatBitsToInt(temp_203);
    temp_232 = floatBitsToInt(temp_202);
    if (!temp_201)
    {
        temp_218 = 0.0;
    }
    temp_233 = temp_218;
    temp_234 = temp_233;
    if (!(!temp_201))
    {
        temp_235 = (-(temp_23)) > fp_c3.data[0x315].y;
        temp_236 = temp_206 + fp_c3.data[0x307].w;
        temp_237 = temp_209 + fp_c3.data[0x30B].w;
        temp_238 = temp_212 + fp_c3.data[0x30F].w;
        temp_239 = temp_203 + fp_c3.data[0x304].w;
        temp_240 = temp_204 + fp_c3.data[0x305].w;
        temp_241 = temp_205 + fp_c3.data[0x306].w;
        temp_242 = temp_207 + fp_c3.data[0x308].w;
        temp_243 = fma(temp_196, fp_c3.data[0x309].z, fma(temp_194, fp_c3.data[0x309].x, temp_193 * fp_c3.data[0x309].y)) + fp_c3.data[0x309].w;
        temp_244 = 2;
        temp_245 = temp_236;
        temp_246 = temp_239;
        temp_247 = temp_240;
        temp_248 = temp_241;
        temp_249 = floatBitsToInt(temp_241);
        temp_250 = floatBitsToInt(temp_240);
        temp_251 = floatBitsToInt(temp_236);
        temp_252 = floatBitsToInt(temp_239);
        temp_223 = floatBitsToInt(temp_242);
        temp_226 = floatBitsToInt(temp_238);
        temp_227 = floatBitsToInt(temp_237);
        if (!temp_235)
        {
            temp_244 = 1;
        }
        temp_253 = temp_244;
        temp_254 = temp_208 + fp_c3.data[0x30A].w;
        temp_255 = temp_253;
        temp_222 = floatBitsToInt(temp_254);
        if (!((-(temp_23)) > fp_c3.data[0x315].x))
        {
            temp_255 = !temp_235 ? 0 : 1;
        }
        temp_256 = temp_255;
        temp_257 = fma(temp_196, fp_c3.data[0x30C].z, fma(temp_194, fp_c3.data[0x30C].x, temp_193 * fp_c3.data[0x30C].y)) + fp_c3.data[0x30C].w;
        temp_258 = temp_210 + fp_c3.data[0x30D].w;
        temp_259 = temp_211 + fp_c3.data[0x30E].w;
        temp_260 = temp_256 + 1;
        temp_261 = intBitsToFloat(temp_256);
        if (!((-(temp_23)) > fp_c3.data[0x315].z))
        {
            temp_260 = temp_256;
        }
        temp_262 = temp_260;
        temp_263 = min(temp_262, 2) << 4;
        temp_264 = temp_263 == 0;
        temp_265 = temp_263 == 16;
        temp_266 = temp_263 == 32;
        temp_267 = intBitsToFloat(temp_262);
        temp_268 = temp_266;
        if (temp_264)
        {
            temp_219 = temp_236;
        }
        temp_269 = temp_219;
        temp_270 = temp_269;
        if (temp_265)
        {
            temp_270 = temp_237;
        }
        temp_271 = temp_270;
        temp_272 = temp_271;
        if (temp_266)
        {
            temp_272 = temp_238;
        }
        temp_273 = temp_272;
        temp_274 = floatBitsToInt(temp_273);
        if (temp_264)
        {
            temp_261 = temp_239;
        }
        temp_275 = temp_261;
        temp_276 = 1.0 / temp_273;
        temp_277 = temp_275;
        if (temp_264)
        {
            temp_220 = temp_240;
            temp_221 = temp_241;
        }
        temp_278 = temp_220;
        temp_279 = temp_221;
        temp_280 = temp_278;
        temp_281 = temp_279;
        if (temp_265)
        {
            temp_277 = temp_242;
            temp_280 = temp_243;
            temp_281 = temp_254;
        }
        temp_282 = temp_277;
        temp_283 = temp_280;
        temp_284 = temp_281;
        temp_285 = temp_282;
        temp_286 = temp_283;
        temp_287 = temp_284;
        if (temp_266)
        {
            temp_285 = temp_257;
            temp_286 = temp_258;
            temp_287 = temp_259;
        }
        temp_288 = temp_285;
        temp_289 = temp_286;
        temp_290 = temp_287;
        temp_291 = temp_276 * temp_288;
        temp_292 = texture(fp_t_tcb_20, vec4(temp_291, temp_276 * temp_289, float(int(clamp(uint(max(roundEven(float(temp_262)), 0.0)), 0u, 0xFFFFu))), clamp(temp_276 * temp_290, 0.0, 1.0)));
        temp_293 = temp_262 != 0;
        temp_294 = temp_276;
        temp_295 = temp_291;
        temp_296 = temp_291;
        if (!temp_293)
        {
            temp_274 = -1;
            temp_294 = 0.0;
        }
        temp_297 = temp_274;
        temp_298 = temp_294;
        temp_299 = temp_297;
        temp_300 = temp_298;
        if (!(!temp_293))
        {
            temp_301 = temp_262 + -1;
            temp_302 = temp_301 << 2;
            temp_303 = temp_302 == 0;
            temp_304 = temp_302 == 4;
            temp_305 = temp_302 == 8;
            temp_306 = temp_302 == 12;
            temp_307 = intBitsToFloat(temp_302);
            temp_267 = intBitsToFloat(temp_301);
            temp_268 = temp_305;
            if (temp_303)
            {
                temp_295 = fp_c6.data[65].x;
            }
            temp_308 = temp_295;
            temp_309 = temp_308;
            if (temp_304)
            {
                temp_309 = fp_c6.data[65].y;
            }
            temp_310 = temp_309;
            temp_311 = temp_310;
            if (temp_305)
            {
                temp_311 = fp_c6.data[65].z;
            }
            temp_312 = temp_311;
            temp_313 = temp_312;
            if (temp_306)
            {
                temp_313 = fp_c6.data[65].w;
            }
            temp_314 = temp_313;
            temp_296 = temp_314;
            if (temp_303)
            {
                temp_307 = fp_c3.data[0x315].x;
            }
            temp_315 = temp_307;
            temp_316 = temp_315;
            if (temp_304)
            {
                temp_316 = fp_c3.data[0x315].y;
            }
            temp_317 = temp_316;
            temp_318 = temp_317;
            if (temp_305)
            {
                temp_318 = fp_c3.data[0x315].z;
            }
            temp_319 = temp_318;
            temp_320 = temp_319;
            if (temp_306)
            {
                temp_320 = fp_c3.data[0x315].w;
            }
            temp_321 = temp_320;
            temp_322 = (-(temp_23)) + (-(temp_321));
            temp_299 = !(!(temp_322 < temp_314)) ? temp_301 : -1;
            temp_300 = clamp(temp_322 * (1.0 / temp_314), 0.0, 1.0);
        }
        temp_323 = temp_299;
        temp_324 = temp_300;
        temp_325 = temp_267;
        temp_326 = temp_268;
        temp_327 = temp_296;
        temp_328 = temp_323 != -1;
        temp_329 = clamp(fma((-(temp_23)), fp_c6.data[66].x, (-(fp_c6.data[66].y))), 0.0, 1.0);
        temp_330 = temp_325;
        temp_331 = temp_326;
        temp_332 = temp_327;
        temp_229 = floatBitsToInt(temp_329);
        if (!temp_328)
        {
            temp_330 = temp_292;
        }
        temp_333 = temp_330;
        temp_334 = temp_333;
        if (!(!temp_328))
        {
            temp_335 = min(temp_323, 2) << 4;
            temp_336 = temp_335 == 16;
            temp_337 = temp_335 == 32;
            temp_331 = temp_337;
            if (temp_336)
            {
                temp_245 = temp_237;
            }
            temp_338 = temp_245;
            temp_339 = temp_338;
            if (temp_337)
            {
                temp_339 = temp_238;
            }
            temp_340 = temp_339;
            if (temp_336)
            {
                temp_246 = temp_242;
            }
            temp_341 = temp_246;
            temp_342 = temp_341;
            if (temp_337)
            {
                temp_342 = temp_257;
            }
            temp_343 = temp_342;
            temp_344 = 1.0 / temp_340;
            temp_252 = floatBitsToInt(temp_343);
            if (temp_336)
            {
                temp_247 = temp_243;
                temp_248 = temp_254;
            }
            temp_345 = temp_247;
            temp_346 = temp_248;
            temp_347 = temp_345;
            temp_348 = temp_346;
            if (temp_337)
            {
                temp_347 = temp_258;
                temp_348 = temp_259;
            }
            temp_349 = temp_347;
            temp_350 = temp_348;
            temp_351 = texture(fp_t_tcb_20, vec4(temp_344 * temp_343, temp_344 * temp_349, float(int(clamp(uint(max(roundEven(float(temp_323)), 0.0)), 0u, 0xFFFFu))), clamp(temp_344 * temp_350, 0.0, 1.0)));
            temp_334 = fma((-(temp_292)) + temp_351, temp_324, temp_292);
            temp_249 = floatBitsToInt(temp_350);
            temp_250 = floatBitsToInt(temp_349);
            temp_251 = floatBitsToInt(temp_344);
            temp_332 = temp_351;
        }
        temp_352 = temp_334;
        temp_353 = temp_249;
        temp_354 = temp_250;
        temp_355 = temp_251;
        temp_356 = temp_331;
        temp_357 = temp_332;
        temp_358 = temp_252;
        temp_234 = max(0.0, (-(fma(temp_329, (-(temp_352)) + 1.0, temp_352))) + 1.0);
        temp_224 = temp_353;
        temp_225 = temp_354;
        temp_228 = temp_355;
        temp_87 = temp_356;
        temp_230 = temp_357;
        temp_231 = temp_358;
    }
    temp_359 = temp_234;
    temp_360 = temp_222;
    temp_361 = temp_223;
    temp_362 = temp_224;
    temp_363 = temp_225;
    temp_364 = temp_226;
    temp_365 = temp_227;
    temp_366 = temp_228;
    temp_367 = temp_87;
    temp_368 = temp_229;
    temp_369 = temp_230;
    temp_370 = temp_231;
    temp_371 = 0.0 != fp_c6.data[64].w;
    temp_372 = temp_369;
    temp_373 = temp_360;
    temp_374 = temp_361;
    temp_375 = temp_362;
    temp_376 = temp_363;
    temp_377 = temp_364;
    temp_378 = temp_365;
    temp_379 = temp_366;
    temp_380 = temp_367;
    temp_381 = temp_368;
    temp_382 = temp_370;
    temp_383 = temp_359;
    temp_384 = temp_364;
    temp_385 = temp_365;
    temp_386 = temp_366;
    temp_387 = temp_370;
    temp_388 = temp_359;
    temp_389 = temp_364;
    temp_390 = temp_365;
    temp_391 = temp_366;
    temp_392 = temp_370;
    if (!temp_371)
    {
        temp_372 = 1.0;
    }
    temp_393 = temp_372;
    temp_394 = temp_393;
    if (!(!temp_371))
    {
        temp_395 = (min(max(0, int(trunc(log2(max(temp_23 * fp_c3.data[151].x, 1.0)) * 0.693147182 * fp_c3.data[150].w))), -2 + floatBitsToInt(fp_c3.data[149].z) + 1) * floatBitsToInt(fp_c3.data[148].y) + min(max(0, int(trunc(temp_12 * float(floatBitsToInt(fp_c3.data[148].x))))), -2 + floatBitsToInt(fp_c3.data[148].x) + 1) * floatBitsToInt(fp_c3.data[149].y) + min(max(0, int(trunc(temp_11 * float(floatBitsToInt(fp_c3.data[149].y))))), -2 + floatBitsToInt(fp_c3.data[149].y) + 1)) * floatBitsToInt(fp_c3.data[148].w) + floatBitsToInt(fp_c3.data[148].z) << 2;
        temp_395 = floatBitsToInt(readInvocationARB(intBitsToFloat(temp_395), gl_SubGroupInvocationARB & 0xFFFFFFFCu));
        temp_396 = uintBitsToFloat(fp_s0.data[int(uint(temp_395 + 8) >> 2)]);
        temp_397 = floatBitsToInt(temp_396) > 0;
        temp_398 = intBitsToFloat(temp_395);
        if (!temp_397)
        {
            temp_398 = 1.0;
        }
        temp_399 = temp_398;
        temp_400 = temp_399;
        if (!(!temp_397))
        {
            temp_401 = 0;
            temp_402 = undef;
            temp_403 = undef;
            temp_404 = undef;
            temp_405 = 0.0;
            temp_406 = undef;
            temp_407 = temp_359;
            temp_408 = 0;
            temp_409 = 1.0;
            do
            {
                temp_410 = temp_401;
                temp_411 = temp_373;
                temp_412 = temp_374;
                temp_413 = temp_375;
                temp_414 = temp_376;
                temp_415 = temp_377;
                temp_416 = temp_378;
                temp_417 = temp_379;
                temp_418 = temp_380;
                temp_419 = temp_381;
                temp_420 = temp_232;
                temp_421 = temp_402;
                temp_422 = temp_403;
                temp_423 = temp_404;
                temp_424 = temp_405;
                temp_425 = temp_406;
                temp_426 = floatBitsToInt(temp_407);
                temp_427 = temp_408;
                temp_428 = temp_409;
                temp_429 = temp_382;
                temp_430 = uintBitsToFloat(fp_s0.data[int(uint(int(fp_s0.data[int(uint(temp_395 + 12) >> 2)]) + floatBitsToInt(fp_c3.data[149].x) + temp_410 << 2) >> 2)]);
                temp_431 = floatBitsToInt(temp_430) * 96;
                temp_432 = temp_431 + 96;
                temp_433 = uintBitsToFloat(fp_s1.data[int(uint(temp_432) >> 2)]);
                temp_434 = uintBitsToFloat(fp_s1.data[int(uint(temp_432 + 8) >> 2)]);
                temp_435 = uintBitsToFloat(fp_s1.data[int(uint(temp_432 + 12) >> 2)]);
                temp_436 = temp_410 + 1;
                temp_437 = temp_431 + 80;
                temp_401 = temp_436;
                temp_438 = temp_418;
                temp_439 = temp_421;
                temp_440 = temp_422;
                temp_441 = temp_423;
                temp_442 = temp_424;
                temp_443 = temp_425;
                temp_444 = temp_419;
                temp_445 = temp_420;
                temp_446 = temp_421;
                temp_447 = temp_422;
                temp_448 = temp_423;
                temp_449 = temp_424;
                temp_450 = temp_425;
                temp_451 = temp_424;
                temp_452 = temp_427;
                temp_453 = intBitsToFloat(temp_426);
                temp_454 = temp_428;
                temp_455 = temp_411;
                temp_456 = temp_412;
                temp_457 = temp_413;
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
                temp_471 = intBitsToFloat(temp_427);
                temp_472 = temp_428;
                temp_473 = temp_429;
                if (!(int(fp_s1.data[int(uint(temp_431 + 16) >> 2)]) != 202 || !((floatBitsToInt(temp_433) | int(fp_s1.data[int(uint(temp_432 + 4) >> 2)])) != 0)))
                {
                    temp_474 = floatBitsToInt(temp_430) * 96 + 32;
                    temp_475 = temp_474 + 32;
                    temp_476 = uintBitsToFloat(fp_s1.data[int(uint(temp_475 + 12) >> 2)]);
                    temp_477 = temp_474 + 16;
                    temp_478 = uintBitsToFloat(fp_s1.data[int(uint(temp_474 + 4) >> 2)]);
                    temp_479 = uintBitsToFloat(fp_s1.data[int(uint(temp_474 + 8) >> 2)]);
                    temp_480 = uintBitsToFloat(fp_s1.data[int(uint(temp_474 + 12) >> 2)]);
                    temp_481 = uintBitsToFloat(fp_s1.data[int(uint(temp_477) >> 2)]);
                    temp_482 = temp_476 + fma(temp_197, uintBitsToFloat(fp_s1.data[int(uint(temp_475 + 8) >> 2)]), fma(temp_199, uintBitsToFloat(fp_s1.data[int(uint(temp_475) >> 2)]), temp_200 * uintBitsToFloat(fp_s1.data[int(uint(temp_475 + 4) >> 2)])));
                    temp_483 = fma(temp_199, temp_481, temp_200 * uintBitsToFloat(fp_s1.data[int(uint(temp_477 + 4) >> 2)]));
                    temp_484 = uintBitsToFloat(fp_s1.data[int(uint(temp_477 + 12) >> 2)]) + fma(temp_197, uintBitsToFloat(fp_s1.data[int(uint(temp_477 + 8) >> 2)]), temp_483);
                    temp_485 = temp_480 + fma(temp_197, temp_479, fma(temp_199, uintBitsToFloat(fp_s1.data[int(uint(temp_474) >> 2)]), temp_200 * temp_478));
                    temp_486 = floatBitsToInt(temp_478);
                    temp_487 = floatBitsToInt(temp_479);
                    temp_488 = floatBitsToInt(temp_480);
                    temp_489 = floatBitsToInt(temp_483);
                    temp_490 = floatBitsToInt(temp_485);
                    temp_491 = floatBitsToInt(temp_484);
                    temp_492 = floatBitsToInt(temp_485);
                    temp_493 = floatBitsToInt(temp_484);
                    temp_494 = floatBitsToInt(temp_481);
                    temp_455 = floatBitsToInt(temp_476);
                    temp_456 = floatBitsToInt(temp_478);
                    temp_457 = floatBitsToInt(temp_479);
                    temp_458 = floatBitsToInt(temp_480);
                    temp_459 = floatBitsToInt(temp_483);
                    temp_460 = floatBitsToInt(temp_485);
                    temp_461 = floatBitsToInt(temp_484);
                    temp_473 = floatBitsToInt(temp_481);
                    if (!(temp_482 >= 1.0))
                    {
                        temp_495 = uintBitsToFloat(fp_s1.data[int(uint(temp_437) >> 2)]);
                        temp_496 = uintBitsToFloat(fp_s1.data[int(uint(temp_437 + 4) >> 2)]);
                        temp_497 = uintBitsToFloat(fp_s1.data[int(uint(temp_437 + 8) >> 2)]);
                        temp_498 = uintBitsToFloat(fp_s1.data[int(uint(temp_437 + 12) >> 2)]);
                        temp_499 = float(bitfieldExtract(floatBitsToUint(temp_495) >> 2, 0, 2));
                        temp_500 = temp_499 != 1.0;
                        temp_501 = temp_500;
                        temp_502 = floatBitsToInt(temp_498);
                        if (!temp_500)
                        {
                            temp_438 = false;
                        }
                        temp_503 = temp_438;
                        temp_504 = temp_503;
                        if (!(!temp_500))
                        {
                            temp_505 = fma(abs(fma(temp_11, 2.0, -1.0) * fp_c3.data[15].z) * 0.714285731 * (abs(fma(temp_11, 2.0, -1.0) * fp_c3.data[15].z) * 0.714285731), -0.899999976, 0.899999976);
                            temp_506 = (temp_499 + -1.0) * ((-(abs(fma(temp_12, 2.0, -1.0) * fp_c6.data[40].y))) + temp_505);
                            temp_486 = floatBitsToInt(temp_506);
                            temp_487 = floatBitsToInt(temp_505);
                            temp_488 = 0x3F800000;
                            temp_489 = 0x3F666666;
                            temp_504 = temp_506 < 0.0;
                        }
                        temp_507 = temp_486;
                        temp_508 = temp_487;
                        temp_509 = temp_488;
                        temp_510 = temp_489;
                        temp_511 = temp_504;
                        temp_512 = temp_507;
                        temp_513 = temp_508;
                        temp_514 = temp_509;
                        temp_515 = temp_510;
                        temp_516 = temp_511;
                        if (temp_511)
                        {
                            temp_501 = false;
                        }
                        temp_517 = temp_501;
                        temp_518 = bitfieldExtract(floatBitsToUint(temp_434), 0, 4);
                        temp_519 = float(bitfieldExtract(floatBitsToUint(temp_434) >> 4, 0, 12));
                        temp_520 = bitfieldExtract(floatBitsToUint(temp_495), 0, 2);
                        temp_521 = float(bitfieldExtract(floatBitsToUint(temp_495) >> 4, 0, 12));
                        temp_522 = temp_517;
                        temp_523 = temp_517;
                        if (!temp_511)
                        {
                            temp_524 = float(bitfieldExtract(floatBitsToUint(temp_497), 8, 8));
                            temp_525 = int(temp_518) != 2;
                            temp_526 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_498)).y;
                            temp_527 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_496)).x;
                            temp_528 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_498)).x + fp_c3.data[12].w;
                            temp_529 = temp_526 + temp_528;
                            temp_530 = (-(temp_527)) + (-0.0 + unpackHalf2x16(floatBitsToUint(temp_496)).y);
                            temp_531 = sqrt(temp_25) + (-(temp_527));
                            temp_532 = float(bitfieldExtract(floatBitsToUint(temp_497), 16, 8));
                            temp_533 = ((-(temp_524)) + float(bitfieldExtract(floatBitsToUint(temp_497), 0, 8))) * 0.00392156886;
                            temp_534 = 1.0 / ((-(temp_529)) + ((-(temp_526)) + temp_528));
                            temp_535 = ((-(temp_532)) + float(bitfieldExtract(floatBitsToUint(temp_497), 24, 8))) * 0.00392156886;
                            temp_536 = clamp(fma(temp_524, -0.00392156886, (-(temp_482)) + 1.0) * (1.0 / temp_533), 0.0, 1.0) * 0.00392156886;
                            temp_537 = 1.0 / temp_535;
                            temp_538 = (-(clamp(temp_531 * (1.0 / temp_530), 0.0, 1.0))) + 1.0;
                            temp_539 = (-(clamp(fma(temp_532, -0.00392156886, (-(clamp((temp_40 + (-(temp_529))) * temp_534, 0.0, 1.0))) + 1.0) * temp_537, 0.0, 1.0))) + 1.0;
                            temp_540 = clamp(temp_539 * (temp_538 * (float(bitfieldExtract(floatBitsToUint(temp_495), 24, 8)) * temp_536)), 0.0, 1.0);
                            temp_541 = clamp(temp_538 * (float(bitfieldExtract(floatBitsToUint(temp_495), 16, 8)) * temp_536), 0.0, 1.0);
                            temp_542 = temp_540;
                            temp_543 = temp_533;
                            temp_544 = floatBitsToInt(temp_538);
                            temp_545 = floatBitsToInt(temp_539);
                            temp_546 = floatBitsToInt(temp_531);
                            temp_547 = floatBitsToInt(temp_534);
                            temp_548 = floatBitsToInt(temp_530);
                            temp_549 = floatBitsToInt(temp_535);
                            temp_550 = floatBitsToInt(temp_537);
                            temp_551 = temp_525;
                            temp_552 = temp_525;
                            temp_502 = floatBitsToInt(temp_538);
                            temp_512 = floatBitsToInt(temp_539);
                            temp_513 = floatBitsToInt(temp_531);
                            temp_514 = floatBitsToInt(temp_534);
                            temp_515 = floatBitsToInt(temp_530);
                            temp_516 = temp_525;
                            temp_444 = floatBitsToInt(temp_535);
                            temp_445 = floatBitsToInt(temp_541);
                            temp_494 = floatBitsToInt(temp_537);
                            if (!temp_525)
                            {
                                temp_542 = temp_540 * ((-(clamp(sqrt(fma(temp_16 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_435)).y + fp_c3.data[13].w)), temp_16 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_435)).y + fp_c3.data[13].w)), fma(temp_15 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_434)).y + fp_c3.data[11].w)), temp_15 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_434)).y + fp_c3.data[11].w)), (temp_40 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_435)).x + fp_c3.data[12].w))) * (temp_40 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_435)).x + fp_c3.data[12].w)))))) * 3.33333325, 0.0, 1.0))) + 1.0);
                            }
                            temp_553 = temp_542;
                            temp_554 = temp_541 != (-(temp_553));
                            if (!temp_554)
                            {
                                temp_522 = false;
                            }
                            temp_555 = temp_522;
                            temp_523 = temp_555;
                            if (!(!temp_554))
                            {
                                temp_556 = int(temp_520) != 0;
                                if (!temp_556)
                                {
                                    temp_557 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_485, temp_484, temp_482), 0.0);
                                    temp_558 = temp_557;
                                }
                                else
                                {
                                    temp_559 = uint(int(min(uint(int(temp_520) + -1), 3u)) << 2) >> 2;
                                    temp_560 = fp_c1.data[int(temp_559 >> 2)][int(temp_559) & 3];
                                    if (!(floatBitsToInt(temp_560) == 0x3530))
                                    {
                                        temp_561 = floatBitsToInt(temp_560) == 0x36B0;
                                        if (!temp_561)
                                        {
                                            temp_562 = true;
                                        }
                                    }
                                    if (!temp_561)
                                    {
                                        if (!temp_562)
                                        {
                                            temp_563 = fma(temp_521, 3.05250323E-05, temp_484);
                                            temp_564 = fma(temp_521, 3.05250323E-05, temp_485);
                                            temp_565 = fma(temp_521, -3.05250323E-05, temp_485);
                                            temp_566 = fma(temp_521, -3.05250323E-05, temp_484);
                                            temp_567 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_564, temp_563, temp_482), 0.0);
                                            temp_568 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_565, temp_563, temp_482), 0.0);
                                            temp_569 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_564, temp_566, temp_482), 0.0);
                                            temp_570 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_565, temp_566, temp_482), 0.0);
                                            temp_544 = floatBitsToInt(temp_569);
                                            temp_545 = floatBitsToInt(temp_570);
                                            temp_546 = floatBitsToInt(temp_433);
                                            temp_547 = floatBitsToInt(temp_482);
                                            temp_548 = floatBitsToInt(temp_482);
                                            temp_442 = temp_433;
                                            temp_558 = (temp_567 + temp_568 + temp_569 + temp_570) * 0.25;
                                            temp_550 = floatBitsToInt(temp_433);
                                        }
                                    }
                                    if (false || temp_562 || temp_561)
                                    {
                                        if (!temp_562 || temp_561)
                                        {
                                            temp_561 = false;
                                            temp_571 = fma(temp_521, 6.10500647E-05, temp_484);
                                            temp_572 = fma(temp_521, 6.10500647E-05, temp_485);
                                            temp_573 = fma(temp_521, -6.10500647E-05, temp_485);
                                            temp_574 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_485, temp_571, temp_482), 0.0);
                                            temp_575 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_572, temp_571, temp_482), 0.0);
                                            temp_576 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_573, temp_571, temp_482), 0.0);
                                            temp_577 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_572, temp_484, temp_482), 0.0);
                                            temp_578 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_485, temp_484, temp_482), 0.0);
                                            temp_579 = fma(temp_521, -6.10500647E-05, temp_484);
                                            temp_580 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_573, temp_484, temp_482), 0.0);
                                            temp_581 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_572, temp_579, temp_482), 0.0);
                                            temp_582 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_485, temp_579, temp_482), 0.0);
                                            temp_583 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_573, temp_579, temp_482), 0.0);
                                            temp_584 = temp_578 + (temp_575 + temp_574 + temp_576 + temp_577) + temp_580 + temp_581 + temp_582 + temp_583;
                                            temp_544 = floatBitsToInt(temp_579);
                                            temp_545 = floatBitsToInt(temp_484);
                                            temp_546 = floatBitsToInt(temp_433);
                                            temp_547 = floatBitsToInt(temp_482);
                                            temp_548 = floatBitsToInt(temp_482);
                                            temp_549 = floatBitsToInt(temp_482);
                                            temp_439 = floatBitsToInt(temp_575);
                                            temp_440 = floatBitsToInt(temp_584);
                                            temp_441 = floatBitsToInt(temp_577);
                                            temp_442 = temp_433;
                                            temp_558 = temp_584 * 0.111111112;
                                            temp_550 = floatBitsToInt(temp_433);
                                        }
                                        if (false || temp_562)
                                        {
                                            temp_562 = false;
                                            temp_585 = int(temp_520) != 3;
                                            if (temp_585)
                                            {
                                                temp_543 = 0.0;
                                            }
                                            temp_586 = temp_543;
                                            temp_558 = temp_586;
                                            if (!temp_585)
                                            {
                                                temp_587 = fma(temp_521, 9.15751007E-05, temp_484);
                                                temp_588 = fma(temp_521, 9.15751007E-05, temp_485);
                                                temp_589 = fma(temp_521, 3.05250323E-05, temp_485);
                                                temp_590 = fma(temp_521, -3.05250323E-05, temp_485);
                                                temp_591 = fma(temp_521, -9.15751007E-05, temp_485);
                                                temp_592 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_588, temp_587, temp_482), 0.0);
                                                temp_593 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_589, temp_587, temp_482), 0.0);
                                                temp_594 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_590, temp_587, temp_482), 0.0);
                                                temp_595 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_591, temp_587, temp_482), 0.0);
                                                temp_596 = fma(temp_521, 3.05250323E-05, temp_484);
                                                temp_597 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_588, temp_596, temp_482), 0.0);
                                                temp_598 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_589, temp_596, temp_482), 0.0);
                                                temp_599 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_590, temp_596, temp_482), 0.0);
                                                temp_600 = fma(temp_521, -3.05250323E-05, temp_484);
                                                temp_601 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_591, temp_596, temp_482), 0.0);
                                                temp_602 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_588, temp_600, temp_482), 0.0);
                                                temp_603 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_589, temp_600, temp_482), 0.0);
                                                temp_604 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_590, temp_600, temp_482), 0.0);
                                                temp_605 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_591, temp_600, temp_482), 0.0);
                                                temp_606 = fma(temp_521, -9.15751007E-05, temp_484);
                                                temp_607 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_588, temp_606, temp_482), 0.0);
                                                temp_608 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_589, temp_606, temp_482), 0.0);
                                                temp_609 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_590, temp_606, temp_482), 0.0);
                                                temp_610 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_591, temp_606, temp_482), 0.0);
                                                temp_611 = temp_604 + (temp_603 + (temp_599 + (temp_598 + (temp_592 + temp_593 + temp_594 + temp_595 + temp_597)) + temp_601 + temp_602)) + temp_605 + temp_607 + temp_608 + temp_609 + temp_610;
                                                temp_544 = floatBitsToInt(temp_608);
                                                temp_545 = floatBitsToInt(temp_609);
                                                temp_546 = floatBitsToInt(temp_588);
                                                temp_547 = floatBitsToInt(temp_607);
                                                temp_548 = floatBitsToInt(temp_482);
                                                temp_549 = floatBitsToInt(temp_482);
                                                temp_439 = floatBitsToInt(temp_611);
                                                temp_442 = temp_433;
                                                temp_558 = temp_611 * 0.0625;
                                                temp_550 = floatBitsToInt(temp_433);
                                            }
                                        }
                                    }
                                }
                                temp_612 = temp_544;
                                temp_613 = temp_545;
                                temp_614 = temp_546;
                                temp_615 = temp_547;
                                temp_616 = temp_548;
                                temp_617 = temp_549;
                                temp_618 = temp_439;
                                temp_619 = temp_440;
                                temp_620 = temp_441;
                                temp_621 = temp_442;
                                temp_622 = temp_558;
                                temp_623 = temp_550;
                                temp_624 = temp_621;
                                temp_625 = temp_612;
                                temp_626 = temp_613;
                                temp_627 = temp_614;
                                temp_628 = temp_615;
                                temp_629 = temp_616;
                                temp_630 = temp_617;
                                temp_631 = temp_618;
                                temp_632 = temp_619;
                                temp_633 = temp_620;
                                temp_634 = temp_623;
                                if (!(!(int(temp_518) >= 2)))
                                {
                                    temp_635 = temp_525;
                                    if (!temp_635)
                                    {
                                        temp_636 = fma(temp_519, 6.10500647E-05, temp_484);
                                        temp_637 = fma(temp_519, 6.10500647E-05, temp_485);
                                        temp_638 = fma(temp_519, -6.10500647E-05, temp_485);
                                        temp_639 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_637, temp_636, temp_482), 0.0);
                                        temp_640 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_485, temp_636, temp_482), 0.0);
                                        temp_641 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_638, temp_636, temp_482), 0.0);
                                        temp_642 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_637, temp_484, temp_482), 0.0);
                                        temp_643 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_485, temp_484, temp_482), 0.0);
                                        temp_644 = fma(temp_519, -6.10500647E-05, temp_484);
                                        temp_645 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_638, temp_484, temp_482), 0.0);
                                        temp_646 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_637, temp_644, temp_482), 0.0);
                                        temp_647 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_485, temp_644, temp_482), 0.0);
                                        temp_648 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_638, temp_644, temp_482), 0.0);
                                        temp_625 = floatBitsToInt(temp_648);
                                        temp_626 = floatBitsToInt(temp_482);
                                        temp_627 = floatBitsToInt(temp_433);
                                        temp_628 = floatBitsToInt(temp_647);
                                        temp_629 = floatBitsToInt(temp_644);
                                        temp_491 = floatBitsToInt(temp_644);
                                        temp_630 = floatBitsToInt(temp_482);
                                        temp_649 = (temp_643 + (temp_639 + temp_640 + temp_641 + temp_642) + temp_645 + temp_646 + temp_647 + temp_648) * 0.111111112;
                                        temp_634 = floatBitsToInt(temp_638);
                                        temp_650 = true;
                                    }
                                }
                                if (!temp_650 || temp_635)
                                {
                                    if (!temp_635)
                                    {
                                        temp_651 = int(temp_518) != 1;
                                        temp_551 = temp_651;
                                        temp_552 = temp_651;
                                    }
                                    if (!temp_651 && !temp_635)
                                    {
                                        if (!temp_556)
                                        {
                                            temp_652 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_485, temp_484, temp_482), 0.0);
                                            temp_649 = temp_652;
                                            temp_650 = true;
                                        }
                                        else
                                        {
                                            temp_653 = uint((int(min(uint(int(temp_520) + -1), 3u)) << 2) + 16) >> 2;
                                            temp_654 = fp_c1.data[int(temp_653 >> 2)][int(temp_653) & 3];
                                            if (!(floatBitsToInt(temp_654) == 0x4210))
                                            {
                                                temp_655 = floatBitsToInt(temp_654) == 0x4390;
                                                if (!temp_655)
                                                {
                                                    temp_656 = true;
                                                }
                                            }
                                            if (!temp_655)
                                            {
                                                if (!temp_656)
                                                {
                                                    temp_657 = fma(temp_519, 3.05250323E-05, temp_484);
                                                    temp_658 = fma(temp_519, 3.05250323E-05, temp_485);
                                                    temp_659 = fma(temp_519, -3.05250323E-05, temp_484);
                                                    temp_660 = fma(temp_519, -3.05250323E-05, temp_485);
                                                    temp_661 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_658, temp_657, temp_482), 0.0);
                                                    temp_662 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_660, temp_657, temp_482), 0.0);
                                                    temp_663 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_658, temp_659, temp_482), 0.0);
                                                    temp_664 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_660, temp_659, temp_482), 0.0);
                                                    temp_625 = floatBitsToInt(temp_662);
                                                    temp_626 = floatBitsToInt(temp_663);
                                                    temp_627 = floatBitsToInt(temp_433);
                                                    temp_628 = floatBitsToInt(temp_664);
                                                    temp_629 = floatBitsToInt(temp_659);
                                                    temp_490 = floatBitsToInt(temp_660);
                                                    temp_491 = floatBitsToInt(temp_657);
                                                    temp_649 = (temp_661 + temp_662 + temp_663 + temp_664) * 0.25;
                                                    temp_634 = floatBitsToInt(temp_660);
                                                    temp_650 = true;
                                                }
                                            }
                                            if (!temp_650 || temp_656 || temp_655)
                                            {
                                                if (!temp_656 || temp_655)
                                                {
                                                    temp_655 = false;
                                                    temp_665 = fma(temp_519, 6.10500647E-05, temp_484);
                                                    temp_666 = fma(temp_519, 6.10500647E-05, temp_485);
                                                    temp_667 = fma(temp_519, -6.10500647E-05, temp_485);
                                                    temp_668 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_666, temp_665, temp_482), 0.0);
                                                    temp_669 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_485, temp_665, temp_482), 0.0);
                                                    temp_670 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_667, temp_665, temp_482), 0.0);
                                                    temp_671 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_666, temp_484, temp_482), 0.0);
                                                    temp_672 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_485, temp_484, temp_482), 0.0);
                                                    temp_673 = fma(temp_519, -6.10500647E-05, temp_484);
                                                    temp_674 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_667, temp_484, temp_482), 0.0);
                                                    temp_675 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_666, temp_673, temp_482), 0.0);
                                                    temp_676 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_485, temp_673, temp_482), 0.0);
                                                    temp_677 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_667, temp_673, temp_482), 0.0);
                                                    temp_625 = floatBitsToInt(temp_677);
                                                    temp_626 = floatBitsToInt(temp_482);
                                                    temp_627 = floatBitsToInt(temp_433);
                                                    temp_628 = floatBitsToInt(temp_676);
                                                    temp_629 = floatBitsToInt(temp_673);
                                                    temp_491 = floatBitsToInt(temp_673);
                                                    temp_630 = floatBitsToInt(temp_482);
                                                    temp_649 = (temp_672 + (temp_668 + temp_669 + temp_670 + temp_671) + temp_674 + temp_675 + temp_676 + temp_677) * 0.111111112;
                                                    temp_634 = floatBitsToInt(temp_667);
                                                    temp_650 = true;
                                                }
                                                if (!temp_650 || temp_656)
                                                {
                                                    temp_656 = false;
                                                    temp_678 = int(temp_520) != 3;
                                                    if (temp_678)
                                                    {
                                                        temp_624 = 0.0;
                                                    }
                                                    temp_679 = temp_624;
                                                    temp_649 = temp_679;
                                                    temp_650 = temp_678;
                                                    if (!temp_650)
                                                    {
                                                        temp_680 = fma(temp_519, 9.15751007E-05, temp_484);
                                                        temp_681 = fma(temp_519, 9.15751007E-05, temp_485);
                                                        temp_682 = fma(temp_519, 3.05250323E-05, temp_485);
                                                        temp_683 = fma(temp_519, -3.05250323E-05, temp_485);
                                                        temp_684 = fma(temp_519, -9.15751007E-05, temp_485);
                                                        temp_685 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_681, temp_680, temp_482), 0.0);
                                                        temp_686 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_682, temp_680, temp_482), 0.0);
                                                        temp_687 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_683, temp_680, temp_482), 0.0);
                                                        temp_688 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_684, temp_680, temp_482), 0.0);
                                                        temp_689 = fma(temp_519, 3.05250323E-05, temp_484);
                                                        temp_690 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_681, temp_689, temp_482), 0.0);
                                                        temp_691 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_682, temp_689, temp_482), 0.0);
                                                        temp_692 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_683, temp_689, temp_482), 0.0);
                                                        temp_693 = fma(temp_519, -3.05250323E-05, temp_484);
                                                        temp_694 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_684, temp_689, temp_482), 0.0);
                                                        temp_695 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_682, temp_693, temp_482), 0.0);
                                                        temp_696 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_681, temp_693, temp_482), 0.0);
                                                        temp_697 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_683, temp_693, temp_482), 0.0);
                                                        temp_698 = fma(temp_519, -9.15751007E-05, temp_484);
                                                        temp_699 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_684, temp_693, temp_482), 0.0);
                                                        temp_700 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_681, temp_698, temp_482), 0.0);
                                                        temp_701 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_682, temp_698, temp_482), 0.0);
                                                        temp_702 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_683, temp_698, temp_482), 0.0);
                                                        temp_703 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_684, temp_698, temp_482), 0.0);
                                                        temp_704 = temp_695 + (temp_692 + (temp_691 + (temp_685 + temp_686 + temp_687 + temp_688 + temp_690)) + temp_694 + temp_696);
                                                        temp_705 = temp_697 + temp_704 + temp_699;
                                                        temp_706 = temp_705 + temp_700;
                                                        temp_625 = floatBitsToInt(temp_698);
                                                        temp_626 = floatBitsToInt(temp_698);
                                                        temp_627 = floatBitsToInt(temp_706);
                                                        temp_628 = floatBitsToInt(temp_482);
                                                        temp_629 = floatBitsToInt(temp_482);
                                                        temp_490 = floatBitsToInt(temp_433);
                                                        temp_491 = floatBitsToInt(temp_482);
                                                        temp_630 = floatBitsToInt(temp_698);
                                                        temp_631 = floatBitsToInt(temp_694);
                                                        temp_632 = floatBitsToInt(temp_695);
                                                        temp_633 = floatBitsToInt(temp_704);
                                                        temp_443 = floatBitsToInt(temp_705);
                                                        temp_649 = (temp_706 + temp_701 + temp_702 + temp_703) * 0.0625;
                                                        temp_634 = floatBitsToInt(temp_433);
                                                        temp_650 = true;
                                                    }
                                                }
                                            }
                                        }
                                    }
                                    else
                                    {
                                        temp_635 = false;
                                        temp_707 = temp_551;
                                        temp_552 = temp_707;
                                        temp_649 = temp_622;
                                    }
                                }
                                temp_650 = false;
                                temp_708 = temp_625;
                                temp_709 = temp_626;
                                temp_710 = temp_627;
                                temp_711 = temp_628;
                                temp_712 = temp_629;
                                temp_713 = temp_490;
                                temp_714 = temp_491;
                                temp_715 = temp_552;
                                temp_716 = temp_630;
                                temp_717 = temp_631;
                                temp_718 = temp_632;
                                temp_719 = temp_633;
                                temp_720 = temp_443;
                                temp_721 = temp_649;
                                temp_722 = temp_634;
                                temp_723 = ((-(temp_721)) + 1.0) * temp_553;
                                temp_502 = temp_708;
                                temp_512 = temp_709;
                                temp_513 = temp_710;
                                temp_514 = temp_711;
                                temp_515 = temp_712;
                                temp_492 = temp_713;
                                temp_493 = temp_714;
                                temp_516 = temp_715;
                                temp_444 = temp_716;
                                temp_446 = temp_717;
                                temp_447 = temp_718;
                                temp_448 = temp_719;
                                temp_449 = temp_723;
                                temp_450 = temp_720;
                                temp_451 = temp_723;
                                temp_523 = true;
                                temp_452 = floatBitsToInt(temp_541 * ((-(temp_622)) + 1.0));
                                temp_494 = temp_722;
                            }
                        }
                        temp_724 = temp_502;
                        temp_725 = temp_512;
                        temp_726 = temp_513;
                        temp_727 = temp_514;
                        temp_728 = temp_515;
                        temp_729 = temp_492;
                        temp_730 = temp_493;
                        temp_731 = temp_516;
                        temp_732 = temp_444;
                        temp_733 = temp_445;
                        temp_734 = temp_446;
                        temp_735 = temp_447;
                        temp_736 = temp_448;
                        temp_737 = temp_449;
                        temp_738 = temp_450;
                        temp_739 = temp_451;
                        temp_740 = temp_523;
                        temp_741 = temp_452;
                        temp_742 = temp_494;
                        temp_455 = temp_724;
                        temp_456 = temp_725;
                        temp_457 = temp_726;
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
                        temp_471 = intBitsToFloat(temp_741);
                        temp_473 = temp_742;
                        if (temp_740)
                        {
                            temp_453 = max(intBitsToFloat(temp_426), intBitsToFloat(temp_741));
                            temp_454 = min((-(temp_739)) + 1.0, temp_428);
                        }
                        temp_743 = floatBitsToInt(temp_453);
                        temp_744 = temp_454;
                        temp_470 = temp_743;
                        temp_472 = temp_744;
                    }
                }
                temp_745 = temp_455;
                temp_746 = temp_456;
                temp_747 = temp_457;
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
                temp_761 = floatBitsToInt(temp_471);
                temp_762 = temp_472;
                temp_763 = temp_473;
                temp_373 = temp_745;
                temp_374 = temp_746;
                temp_375 = temp_747;
                temp_376 = temp_748;
                temp_377 = temp_749;
                temp_378 = temp_750;
                temp_379 = temp_751;
                temp_380 = temp_752;
                temp_381 = temp_753;
                temp_232 = temp_754;
                temp_402 = temp_755;
                temp_403 = temp_756;
                temp_404 = temp_757;
                temp_405 = temp_758;
                temp_406 = temp_759;
                temp_407 = intBitsToFloat(temp_760);
                temp_408 = temp_761;
                temp_409 = temp_762;
                temp_382 = temp_763;
                temp_384 = temp_749;
                temp_385 = temp_750;
                temp_386 = temp_751;
                temp_387 = temp_763;
                if (temp_436 >= floatBitsToInt(temp_396))
                {
                    temp_764 = true;
                    if (temp_764)
                    {
                        break;
                    }
                }
            }
            while (true);
            temp_764 = false;
            temp_383 = intBitsToFloat(temp_760);
            temp_400 = temp_762;
        }
        temp_765 = temp_383;
        temp_766 = temp_400;
        temp_767 = temp_384;
        temp_768 = temp_385;
        temp_769 = temp_386;
        temp_770 = temp_387;
        temp_388 = temp_765;
        temp_394 = temp_766;
        temp_389 = temp_767;
        temp_390 = temp_768;
        temp_391 = temp_769;
        temp_392 = temp_770;
    }
    temp_771 = temp_388;
    temp_772 = temp_394;
    temp_773 = temp_389;
    temp_774 = temp_390;
    temp_775 = temp_391;
    temp_776 = temp_392;
    temp_777 = 1.0 / (fma(temp_159, fp_c3.data[40].z, fma(temp_158, fp_c3.data[40].x, temp_156 * fp_c3.data[40].y)) + fp_c3.data[40].w);
    temp_778 = 1.0 / (fma(temp_159, fp_c3.data[37].z, fma(temp_158, fp_c3.data[37].x, temp_156 * fp_c3.data[37].y)) + fp_c3.data[37].w);
    temp_779 = texture(fp_t_tcb_24, vec2((fma(temp_159, fp_c3.data[38].z, fma(temp_158, fp_c3.data[38].x, temp_156 * fp_c3.data[38].y)) + fp_c3.data[38].w) * temp_777, (fma(temp_159, fp_c3.data[39].z, fma(temp_158, fp_c3.data[39].x, temp_156 * fp_c3.data[39].y)) + fp_c3.data[39].w) * temp_777)).x;
    temp_780 = texture(fp_t_tcb_22, vec2((fma(temp_159, fp_c3.data[35].z, fma(temp_158, fp_c3.data[35].x, temp_156 * fp_c3.data[35].y)) + fp_c3.data[35].w) * temp_778, (fma(temp_159, fp_c3.data[36].z, fma(temp_158, fp_c3.data[36].x, temp_156 * fp_c3.data[36].y)) + fp_c3.data[36].w) * temp_778)).x;
    temp_781 = (min(max(0, int(trunc(log2(max(temp_23 * fp_c3.data[151].x, 1.0)) * 0.693147182 * fp_c3.data[150].w))), floatBitsToInt(fp_c3.data[149].z) + -1) * floatBitsToInt(fp_c3.data[148].y) + min(max(0, int(trunc(temp_12 * float(floatBitsToInt(fp_c3.data[148].x))))), floatBitsToInt(fp_c3.data[148].x) + -1) * floatBitsToInt(fp_c3.data[149].y) + min(max(0, int(trunc(temp_11 * float(floatBitsToInt(fp_c3.data[149].y))))), floatBitsToInt(fp_c3.data[149].y) + -1)) * floatBitsToInt(fp_c3.data[148].w) + floatBitsToInt(fp_c3.data[148].z) << 2;
    temp_782 = (-(clamp(fma(clamp(0.0 + temp_122, 0.0, 1.0), -0.5, 0.5), 0.0, 1.0))) + 1.0;
    temp_783 = temp_191 * 0.0199999996;
    temp_784 = clamp(0.0 + temp_191, 0.0, 1.0);
    temp_785 = clamp(fma(clamp(((-(temp_23)) + (-(fp_c6.data[61].x))) * fp_c6.data[61].y, 0.0, 1.0) * fp_c3.data[41].x, (-(temp_780)) + 1.0, ((-(temp_779)) + 1.0) * fp_c3.data[41].y), 0.0, 1.0);
    temp_786 = min(int(fp_s0.data[int(uint(temp_781) >> 2)]), floatBitsToInt(fp_c6.data[113].x)) + 1;
    temp_787 = (-(temp_785)) + 1.0;
    temp_788 = temp_786 > 0;
    temp_789 = clamp(0.0 + fma((-(temp_216)), temp_182, fma((-(temp_215)), temp_180, (-(temp_214 * temp_179)))), 0.0, 1.0);
    temp_790 = temp_785;
    temp_791 = temp_787;
    temp_792 = intBitsToFloat(temp_781);
    temp_793 = temp_773;
    temp_794 = temp_774;
    temp_795 = temp_775;
    temp_796 = temp_776;
    if (!temp_788)
    {
        temp_790 = 0.0;
        temp_791 = 0.0;
        temp_792 = 0.0;
    }
    temp_797 = temp_790;
    temp_798 = temp_791;
    temp_799 = temp_792;
    temp_800 = temp_797;
    temp_801 = temp_798;
    temp_802 = temp_799;
    if (!(!temp_788))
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
            temp_833 = temp_793;
            temp_834 = temp_794;
            temp_835 = temp_795;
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
            temp_850 = temp_796;
            temp_851 = temp_825 != 0;
            temp_852 = temp_827;
            temp_853 = temp_826;
            temp_854 = temp_829;
            temp_855 = temp_830;
            temp_856 = temp_831;
            temp_857 = temp_832;
            temp_858 = temp_833;
            temp_859 = temp_834;
            temp_860 = temp_835;
            temp_861 = temp_836;
            temp_862 = intBitsToFloat(temp_837);
            temp_863 = intBitsToFloat(temp_838);
            temp_864 = temp_839;
            temp_865 = intBitsToFloat(temp_840);
            temp_866 = intBitsToFloat(temp_841);
            temp_867 = temp_842;
            temp_868 = intBitsToFloat(temp_843);
            temp_869 = temp_844;
            temp_870 = temp_845;
            temp_871 = temp_846;
            temp_872 = temp_850;
            temp_873 = temp_847;
            temp_874 = temp_848;
            temp_875 = temp_849;
            if (!temp_851)
            {
                temp_876 = (-(temp_215)) + (-(fp_c6.data[23].y));
                temp_877 = (-(temp_214)) + (-(fp_c6.data[23].x));
                temp_878 = (-(temp_216)) + (-(fp_c6.data[23].z));
                temp_879 = inversesqrt(fma(temp_878, temp_878, fma(temp_877, temp_877, temp_876 * temp_876)));
                temp_880 = temp_876 * temp_879;
                temp_881 = temp_877 * temp_879;
                temp_882 = temp_878 * temp_879;
                temp_854 = temp_102;
                temp_855 = 1.0;
                temp_856 = clamp(fma(temp_182, temp_882, fma(temp_179, temp_881, temp_180 * temp_880)), 0.0, 1.0);
                temp_857 = clamp(fma(temp_182, (-(fp_c6.data[23].z)), fma(temp_179, (-(fp_c6.data[23].x)), temp_180 * (-(fp_c6.data[23].y)))), 0.0, 1.0);
                temp_883 = 1;
                temp_870 = temp_789;
                temp_871 = clamp(fma(temp_882, (-(fp_c6.data[23].z)), fma(temp_881, (-(fp_c6.data[23].x)), temp_880 * (-(fp_c6.data[23].y)))), 0.0, 1.0);
                temp_884 = clamp(fma(min(min((-(max(temp_198, temp_771))) + 1.0, 1.0), 1.0), temp_787, fp_c7.data[0].z), 0.0, 1.0) * fp_c7.data[0].y;
                temp_885 = temp_100;
                temp_886 = temp_101;
            }
            else
            {
                temp_887 = int(fp_s0.data[int(uint(temp_781 + 4) >> 2)]) + 0x3FFFFFFF + temp_825 + floatBitsToInt(fp_c3.data[149].x) << 2;
                temp_888 = temp_887 + floatBitsToInt(fp_c0.data[81].x);
                temp_889 = uintBitsToFloat(fp_s0.data[int(uint(temp_887) >> 2)]);
                temp_890 = uintBitsToFloat(fp_s1.data[int(uint(floatBitsToInt(temp_889) * 96 + 16) >> 2)]);
                temp_891 = floatBitsToInt(temp_890) != 5;
                temp_892 = intBitsToFloat(floatBitsToInt(fp_c0.data[81].y) + (uint(temp_888) < uint(temp_887) ? 1 : 0));
                temp_893 = intBitsToFloat(temp_888);
                if (!temp_891)
                {
                    temp_892 = temp_827;
                    temp_852 = temp_828;
                    temp_853 = 0;
                    temp_893 = intBitsToFloat(temp_826);
                }
                temp_894 = temp_892;
                temp_895 = temp_852;
                temp_896 = temp_853;
                temp_897 = temp_893;
                temp_883 = temp_896;
                temp_884 = temp_895;
                temp_885 = temp_897;
                temp_886 = temp_894;
                if (!(!temp_891))
                {
                    temp_898 = floatBitsToInt(temp_889) * 96 + 32;
                    temp_899 = temp_898 + 16;
                    temp_900 = temp_898 + 32;
                    temp_901 = temp_898 + 48;
                    temp_902 = uintBitsToFloat(fp_s1.data[int(uint(temp_898 + 64 + 4) >> 2)]);
                    temp_903 = uintBitsToFloat(fp_s1.data[int(uint(temp_898) >> 2)]);
                    temp_904 = uintBitsToFloat(fp_s1.data[int(uint(temp_898 + 4) >> 2)]);
                    temp_905 = uintBitsToFloat(fp_s1.data[int(uint(temp_898 + 8) >> 2)]);
                    temp_906 = uintBitsToFloat(fp_s1.data[int(uint(temp_898 + 12) >> 2)]);
                    temp_907 = uintBitsToFloat(fp_s1.data[int(uint(temp_899) >> 2)]);
                    temp_908 = uintBitsToFloat(fp_s1.data[int(uint(temp_899 + 4) >> 2)]);
                    temp_909 = uintBitsToFloat(fp_s1.data[int(uint(temp_899 + 8) >> 2)]);
                    temp_910 = uintBitsToFloat(fp_s1.data[int(uint(temp_899 + 12) >> 2)]);
                    temp_911 = uintBitsToFloat(fp_s1.data[int(uint(temp_900) >> 2)]);
                    temp_912 = uintBitsToFloat(fp_s1.data[int(uint(temp_900 + 4) >> 2)]);
                    temp_913 = uintBitsToFloat(fp_s1.data[int(uint(temp_900 + 8) >> 2)]);
                    temp_914 = uintBitsToFloat(fp_s1.data[int(uint(temp_900 + 12) >> 2)]);
                    temp_915 = uintBitsToFloat(fp_s1.data[int(uint(temp_901 + 4) >> 2)]);
                    temp_916 = uintBitsToFloat(fp_s1.data[int(uint(temp_901 + 8) >> 2)]);
                    temp_917 = uintBitsToFloat(fp_s1.data[int(uint(temp_901 + 12) >> 2)]);
                    temp_918 = temp_910;
                    temp_919 = temp_914;
                    temp_854 = temp_905;
                    temp_858 = floatBitsToInt(temp_915);
                    temp_859 = floatBitsToInt(temp_916);
                    temp_860 = floatBitsToInt(temp_917);
                    temp_885 = temp_903;
                    temp_886 = temp_904;
                    if (!(floatBitsToInt(temp_890) != 0))
                    {
                        temp_920 = temp_40 + (-(temp_908));
                        temp_921 = temp_15 + (-(temp_907));
                        temp_922 = temp_16 + (-(temp_909));
                        temp_923 = fma(temp_922, temp_922, fma(temp_921, temp_921, temp_920 * temp_920));
                        temp_924 = temp_920 * inversesqrt(temp_923);
                        temp_925 = temp_921 * inversesqrt(temp_923);
                        temp_926 = temp_922 * inversesqrt(temp_923);
                        temp_927 = (-(temp_215)) + (-(temp_924));
                        temp_928 = (-(temp_214)) + (-(temp_925));
                        temp_929 = (-(temp_216)) + (-(temp_926));
                        temp_930 = temp_927 * temp_927;
                        temp_931 = inversesqrt(fma(temp_929, temp_929, fma(temp_928, temp_928, temp_930)));
                        temp_932 = temp_906 * sqrt(temp_923) * (temp_906 * sqrt(temp_923));
                        temp_933 = clamp(fma(temp_182, (-(temp_926)), fma(temp_179, (-(temp_925)), temp_180 * (-(temp_924)))), 0.0, 1.0);
                        temp_934 = temp_927 * temp_931;
                        temp_935 = temp_928 * temp_931;
                        temp_936 = temp_929 * temp_931;
                        temp_937 = temp_924 * (-(temp_934));
                        temp_938 = fma(temp_179, temp_935, temp_180 * temp_934);
                        temp_939 = clamp(fma((-(temp_932)), temp_932, 1.0), 0.0, 1.0) * clamp(fma((-(temp_932)), temp_932, 1.0), 0.0, 1.0) * (1.0 / fma(temp_913, temp_923, fma(temp_912, sqrt(temp_923), temp_911)));
                        temp_940 = clamp(fma((-(temp_926)), temp_936, fma((-(temp_925)), temp_935, temp_937)), 0.0, 1.0);
                        temp_941 = clamp(fma(temp_182, temp_936, temp_938), 0.0, 1.0);
                        temp_855 = temp_939;
                        temp_856 = temp_941;
                        temp_857 = temp_933;
                        temp_858 = floatBitsToInt(temp_938);
                        temp_859 = floatBitsToInt(temp_931);
                        temp_860 = floatBitsToInt(temp_930);
                        temp_861 = temp_941;
                        temp_862 = temp_903;
                        temp_863 = temp_904;
                        temp_864 = temp_905;
                        temp_865 = 1.0;
                        temp_866 = temp_789;
                        temp_867 = temp_933;
                        temp_868 = temp_940;
                        temp_869 = temp_939;
                        temp_883 = 1;
                        temp_870 = temp_789;
                        temp_871 = temp_940;
                        temp_884 = 1.0;
                        temp_872 = floatBitsToInt(temp_937);
                    }
                    else if (!(floatBitsToInt(temp_890) != 1))
                    {
                        temp_942 = temp_40 + (-(temp_908));
                        temp_943 = temp_15 + (-(temp_907));
                        temp_944 = temp_16 + (-(temp_909));
                        temp_945 = fma(temp_944, temp_944, fma(temp_943, temp_943, temp_942 * temp_942));
                        temp_946 = temp_942 * inversesqrt(temp_945);
                        temp_947 = temp_943 * inversesqrt(temp_945);
                        temp_948 = temp_944 * inversesqrt(temp_945);
                        temp_949 = (-(temp_215)) + (-(temp_946));
                        temp_950 = (-(temp_214)) + (-(temp_947));
                        temp_951 = (-(temp_216)) + (-(temp_948));
                        temp_952 = fma(temp_916, temp_948, fma(uintBitsToFloat(fp_s1.data[int(uint(temp_901) >> 2)]), temp_947, temp_915 * temp_946));
                        temp_953 = clamp(sqrt(temp_945) * (1.0 / temp_902), 0.0, 1.0);
                        temp_954 = !(temp_952 < temp_914);
                        temp_955 = inversesqrt(fma(temp_951, temp_951, fma(temp_950, temp_950, temp_949 * temp_949)));
                        temp_956 = temp_953 * temp_953;
                        temp_957 = temp_956 * temp_956;
                        temp_958 = temp_949 * temp_955;
                        temp_959 = temp_950 * temp_955;
                        temp_960 = temp_951 * temp_955;
                        temp_961 = temp_946;
                        temp_962 = temp_957;
                        temp_963 = floatBitsToInt(temp_957);
                        temp_964 = temp_952;
                        if (!temp_954)
                        {
                            temp_961 = 0.0;
                        }
                        temp_965 = temp_961;
                        temp_966 = temp_965;
                        temp_967 = temp_965;
                        if (!(!temp_954))
                        {
                            temp_968 = !(temp_910 < temp_952);
                            if (temp_968)
                            {
                                temp_918 = temp_910 + (-(temp_914));
                                temp_919 = (-(temp_914)) + temp_952;
                            }
                            temp_969 = temp_918;
                            temp_970 = temp_919;
                            temp_971 = temp_965;
                            temp_972 = temp_970;
                            if (temp_968)
                            {
                                temp_971 = 1.0 / temp_969;
                            }
                            temp_973 = temp_971;
                            if (temp_968)
                            {
                                temp_966 = temp_973;
                            }
                            temp_974 = temp_966;
                            temp_975 = temp_974;
                            if (temp_968)
                            {
                                temp_972 = clamp(temp_970 * temp_974, 0.0, 1.0);
                            }
                            temp_976 = temp_972;
                            if (!temp_968)
                            {
                                temp_975 = 1.0;
                            }
                            temp_977 = temp_975;
                            temp_978 = temp_957;
                            temp_979 = temp_977;
                            if (temp_968)
                            {
                                temp_978 = log2(abs(temp_976));
                            }
                            temp_980 = temp_978;
                            if (temp_968)
                            {
                                temp_962 = temp_980;
                            }
                            temp_981 = temp_962;
                            temp_982 = temp_981;
                            if (temp_968)
                            {
                                temp_982 = temp_917 * temp_981;
                            }
                            temp_983 = temp_982;
                            temp_984 = temp_977;
                            temp_963 = floatBitsToInt(temp_983);
                            if (temp_968)
                            {
                                temp_984 = exp2(temp_983);
                            }
                            temp_985 = temp_984;
                            if (temp_968)
                            {
                                temp_979 = temp_985;
                            }
                            temp_986 = temp_979;
                            temp_967 = temp_986;
                        }
                        temp_987 = temp_963;
                        temp_988 = temp_967;
                        temp_989 = temp_988 > 0.0;
                        temp_990 = fma(temp_179, (-(temp_947)), temp_180 * (-(temp_946)));
                        temp_991 = fma((-(temp_947)), temp_959, temp_946 * (-(temp_958)));
                        temp_992 = clamp(fma(temp_182, (-(temp_948)), temp_990), 0.0, 1.0);
                        temp_993 = clamp(fma((-(temp_948)), temp_960, temp_991), 0.0, 1.0);
                        temp_994 = clamp(fma(temp_182, temp_960, fma(temp_179, temp_959, temp_180 * temp_958)), 0.0, 1.0);
                        temp_858 = floatBitsToInt(temp_990);
                        temp_859 = temp_987;
                        temp_861 = temp_994;
                        temp_862 = temp_903;
                        temp_863 = temp_904;
                        temp_864 = temp_905;
                        temp_867 = temp_992;
                        temp_868 = temp_993;
                        temp_872 = floatBitsToInt(temp_991);
                        if (!temp_989)
                        {
                            temp_964 = 0.0;
                        }
                        temp_995 = temp_964;
                        temp_996 = temp_995;
                        if (!(!temp_989))
                        {
                            temp_997 = temp_906 * sqrt(temp_945) * (temp_906 * sqrt(temp_945));
                            temp_996 = clamp(fma((-(temp_997)), temp_997, 1.0), 0.0, 1.0) * clamp(fma((-(temp_997)), temp_997, 1.0), 0.0, 1.0) * (1.0 / fma(temp_913, temp_945, fma(temp_912, sqrt(temp_945), temp_911))) * temp_988;
                        }
                        temp_998 = temp_996;
                        temp_999 = (temp_902 != 0.0 ? temp_956 * temp_957 * fma(temp_953, -6.0, 7.0) : 1.0) * temp_998;
                        temp_855 = temp_999;
                        temp_856 = temp_994;
                        temp_857 = temp_992;
                        temp_865 = 1.0;
                        temp_866 = temp_789;
                        temp_869 = temp_999;
                        temp_883 = 1;
                        temp_870 = temp_789;
                        temp_871 = temp_993;
                        temp_884 = 1.0;
                    }
                    else
                    {
                        temp_1000 = temp_217 * temp_217;
                        temp_1001 = fma((-(temp_216)), temp_182, fma((-(temp_215)), temp_180, (-(temp_214 * temp_179))));
                        if (!(floatBitsToInt(temp_890) != 2))
                        {
                            temp_1002 = temp_40 + (-(temp_908));
                            temp_1003 = temp_15 + (-(temp_907));
                            temp_1004 = temp_16 + (-(temp_909));
                            temp_1005 = temp_1001 * 2.0;
                            temp_1006 = fma(temp_179, temp_1005, temp_214);
                            temp_1007 = fma(temp_1004, temp_1004, fma(temp_1003, temp_1003, temp_1002 * temp_1002));
                            temp_1008 = temp_906 * sqrt(temp_1007) * (temp_906 * sqrt(temp_1007));
                            temp_1009 = sqrt(temp_1007) * inversesqrt(temp_1007);
                            temp_1010 = fma(temp_180, temp_1005, temp_215);
                            temp_1011 = fma(temp_182, temp_1005, temp_216);
                            temp_1012 = temp_1003 * temp_1009;
                            temp_1013 = temp_1002 * temp_1009;
                            temp_1014 = temp_1004 * temp_1009;
                            temp_1015 = fma((-(temp_1014)), temp_1011, fma((-(temp_1013)), temp_1010, (-(temp_1012 * temp_1006))));
                            temp_1016 = fma(temp_1010, temp_1015, temp_1013);
                            temp_1017 = fma(temp_1006, temp_1015, temp_1012);
                            temp_1018 = fma(temp_1011, temp_1015, temp_1014);
                            temp_1019 = temp_910 * sqrt(temp_1007);
                            temp_1020 = clamp(0.0 + 1.0 / (temp_910 * sqrt(fma(temp_1018, temp_1018, fma(temp_1017, temp_1017, temp_1016 * temp_1016)))), 0.0, 1.0);
                            temp_1021 = fma(temp_1016, temp_1020, (-(temp_1013)));
                            temp_1022 = fma(temp_1017, temp_1020, (-(temp_1012)));
                            temp_1023 = fma(temp_1018, temp_1020, (-(temp_1014)));
                            temp_1024 = inversesqrt(fma(temp_1023, temp_1023, fma(temp_1022, temp_1022, temp_1021 * temp_1021)));
                            temp_1025 = 1.0 / clamp(fma(1.0 / temp_1019, 0.333333343, temp_1000), 0.0, 1.0);
                            temp_1026 = temp_1021 * temp_1024;
                            temp_1027 = temp_1022 * temp_1024;
                            temp_1028 = temp_1023 * temp_1024;
                            temp_1029 = (-(temp_215)) + temp_1026;
                            temp_1030 = (-(temp_214)) + temp_1027;
                            temp_1031 = (-(temp_216)) + temp_1028;
                            temp_1032 = temp_1029 * temp_1029;
                            temp_1033 = 1.0 / (max(temp_1019, 1.0) * max(temp_1019, 1.0));
                            temp_1034 = inversesqrt(fma(temp_1031, temp_1031, fma(temp_1030, temp_1030, temp_1032)));
                            temp_1035 = clamp(fma(temp_182, temp_1028, fma(temp_179, temp_1027, temp_180 * temp_1026)), 0.0, 1.0);
                            temp_1036 = temp_1029 * temp_1034;
                            temp_1037 = temp_1030 * temp_1034;
                            temp_1038 = temp_1031 * temp_1034;
                            temp_1039 = fma(temp_179, temp_1037, temp_180 * temp_1036);
                            temp_1040 = clamp(fma((-(temp_1008)), temp_1008, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1008)), temp_1008, 1.0), 0.0, 1.0) * (temp_1000 * temp_1025 * (temp_1000 * temp_1025) * temp_1033);
                            temp_1041 = clamp(fma(temp_1028, temp_1038, fma(temp_1027, temp_1037, temp_1026 * temp_1036)), 0.0, 1.0);
                            temp_1042 = clamp(fma(temp_182, temp_1038, temp_1039), 0.0, 1.0);
                            temp_855 = temp_1040;
                            temp_856 = temp_1042;
                            temp_857 = temp_1035;
                            temp_858 = floatBitsToInt(temp_1025);
                            temp_859 = floatBitsToInt(temp_1032);
                            temp_860 = floatBitsToInt(temp_1033);
                            temp_861 = temp_1042;
                            temp_862 = temp_903;
                            temp_863 = temp_904;
                            temp_864 = temp_905;
                            temp_865 = 1.0;
                            temp_866 = temp_789;
                            temp_867 = temp_1035;
                            temp_868 = temp_1041;
                            temp_869 = temp_1040;
                            temp_883 = 1;
                            temp_870 = temp_789;
                            temp_871 = temp_1041;
                            temp_884 = 1.0;
                            temp_872 = floatBitsToInt(temp_1039);
                        }
                        else
                        {
                            temp_1043 = int(min(uint(floatBitsToInt(temp_890) + -100), 4u)) << 2;
                            temp_1044 = uint(temp_1043 + 32) >> 2;
                            temp_1045 = fp_c1.data[int(temp_1044 >> 2)][int(temp_1044) & 3];
                            temp_872 = temp_1043;
                            if (!(floatBitsToInt(temp_1045) == 0x6450))
                            {
                                temp_1046 = floatBitsToInt(temp_1045) == 0x6A10;
                                if (!temp_1046)
                                {
                                    temp_1047 = true;
                                }
                            }
                            if (!temp_1046)
                            {
                                if (!temp_1047)
                                {
                                    temp_1048 = temp_40 + (-(temp_908));
                                    temp_1049 = temp_15 + (-(temp_907));
                                    temp_1050 = temp_16 + (-(temp_909));
                                    temp_1051 = temp_1001 * 2.0;
                                    temp_1052 = fma(temp_179, temp_1051, temp_214);
                                    temp_1053 = fma(temp_180, temp_1051, temp_215);
                                    temp_1054 = fma(temp_182, temp_1051, temp_216);
                                    temp_1055 = fma(temp_1050, temp_1050, fma(temp_1049, temp_1049, temp_1048 * temp_1048));
                                    temp_1056 = temp_906 * sqrt(temp_1055) * (temp_906 * sqrt(temp_1055));
                                    temp_1057 = sqrt(temp_1055) * inversesqrt(temp_1055);
                                    temp_1058 = temp_1049 * temp_1057;
                                    temp_1059 = temp_1048 * temp_1057;
                                    temp_1060 = temp_1050 * temp_1057;
                                    temp_1061 = fma((-(temp_1060)), temp_1054, fma((-(temp_1059)), temp_1053, (-(temp_1058 * temp_1052))));
                                    temp_1062 = fma(temp_1053, temp_1061, temp_1059);
                                    temp_1063 = fma(temp_1052, temp_1061, temp_1058);
                                    temp_1064 = fma(temp_1054, temp_1061, temp_1060);
                                    temp_1065 = clamp(0.0 + 1.0 / (temp_910 * sqrt(fma(temp_1064, temp_1064, fma(temp_1063, temp_1063, temp_1062 * temp_1062)))), 0.0, 1.0);
                                    temp_1066 = fma(temp_1062, temp_1065, (-(temp_1059)));
                                    temp_1067 = fma(temp_1063, temp_1065, (-(temp_1058)));
                                    temp_1068 = fma(temp_1064, temp_1065, (-(temp_1060)));
                                    temp_1069 = 1.0 / clamp(fma(1.0 / (temp_910 * sqrt(temp_1055)), 0.333333343, temp_1000), 0.0, 1.0);
                                    temp_1070 = inversesqrt(fma(temp_1068, temp_1068, fma(temp_1067, temp_1067, temp_1066 * temp_1066)));
                                    temp_1071 = temp_1066 * temp_1070;
                                    temp_1072 = temp_1067 * temp_1070;
                                    temp_1073 = temp_1068 * temp_1070;
                                    temp_1074 = (-(temp_215)) + temp_1071;
                                    temp_1075 = (-(temp_214)) + temp_1072;
                                    temp_1076 = (-(temp_216)) + temp_1073;
                                    temp_1077 = clamp(fma(temp_182, temp_1073, fma(temp_179, temp_1072, temp_180 * temp_1071)), 0.0, 1.0);
                                    temp_1078 = inversesqrt(fma(temp_1076, temp_1076, fma(temp_1075, temp_1075, temp_1074 * temp_1074)));
                                    temp_1079 = clamp(fma((-(temp_1056)), temp_1056, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1056)), temp_1056, 1.0), 0.0, 1.0) * (temp_1000 * temp_1069 * (temp_1000 * temp_1069) * (fma(clamp(fma(temp_32, -0.106382981, 0.148936167), 0.0, 1.0), 0.670000017, 0.0299999993) * (1.0 / fma(max((-(temp_902)) + sqrt(temp_1055), 0.00100000005), max((-(temp_902)) + sqrt(temp_1055), 0.00100000005), 1.0))));
                                    temp_1080 = temp_1074 * temp_1078;
                                    temp_1081 = temp_1075 * temp_1078;
                                    temp_1082 = temp_1076 * temp_1078;
                                    temp_1083 = fma(temp_179, temp_1081, temp_180 * temp_1080);
                                    temp_1084 = clamp(fma(temp_1073, temp_1082, fma(temp_1072, temp_1081, temp_1071 * temp_1080)), 0.0, 1.0);
                                    temp_1085 = clamp(fma(temp_182, temp_1082, temp_1083), 0.0, 1.0);
                                    temp_855 = temp_1079;
                                    temp_856 = temp_1085;
                                    temp_857 = temp_1077;
                                    temp_858 = floatBitsToInt(temp_1083);
                                    temp_859 = floatBitsToInt(temp_1078);
                                    temp_860 = floatBitsToInt(temp_1069);
                                    temp_861 = temp_1085;
                                    temp_862 = temp_903;
                                    temp_863 = temp_904;
                                    temp_864 = temp_905;
                                    temp_865 = 1.0;
                                    temp_866 = temp_789;
                                    temp_867 = temp_1077;
                                    temp_868 = temp_1084;
                                    temp_869 = temp_1079;
                                    temp_883 = 1;
                                    temp_870 = temp_789;
                                    temp_871 = temp_1084;
                                    temp_884 = 1.0;
                                    temp_872 = 0x3F2B851F;
                                }
                            }
                            if (false || temp_1047 || temp_1046)
                            {
                                if (!temp_1047 || temp_1046)
                                {
                                    temp_1046 = false;
                                    temp_854 = 0.0;
                                    temp_855 = 0.0;
                                    temp_856 = 0.0;
                                    temp_857 = 0.0;
                                    temp_861 = 0.0;
                                    temp_862 = 0.0;
                                    temp_863 = 0.0;
                                    temp_864 = 0.0;
                                    temp_865 = 0.0;
                                    temp_866 = 0.0;
                                    temp_867 = 0.0;
                                    temp_868 = 0.0;
                                    temp_869 = 0.0;
                                    temp_883 = 0;
                                    temp_870 = 0.0;
                                    temp_871 = 0.0;
                                    temp_884 = 0.0;
                                    temp_885 = 0.0;
                                    temp_886 = 0.0;
                                }
                                if (false || temp_1047)
                                {
                                    temp_1047 = false;
                                    if (!(!(floatBitsToInt(temp_890) != 103)))
                                    {
                                        temp_854 = temp_839;
                                        temp_855 = temp_844;
                                        temp_856 = temp_836;
                                        temp_857 = temp_842;
                                        temp_883 = 0;
                                        temp_870 = intBitsToFloat(temp_841);
                                        temp_871 = intBitsToFloat(temp_843);
                                        temp_884 = intBitsToFloat(temp_840);
                                        temp_885 = intBitsToFloat(temp_837);
                                        temp_886 = intBitsToFloat(temp_838);
                                    }
                                    else
                                    {
                                        temp_1086 = temp_40 + (-(temp_908));
                                        temp_1087 = temp_15 + (-(temp_907));
                                        temp_1088 = temp_16 + (-(temp_909));
                                        temp_1089 = inversesqrt(fma(temp_1088, temp_1088, fma(temp_1087, temp_1087, temp_1086 * temp_1086)));
                                        temp_1090 = temp_1086 * temp_1089;
                                        temp_1091 = temp_1087 * temp_1089;
                                        temp_1092 = temp_1088 * temp_1089;
                                        temp_1093 = (-(temp_215)) + (-(temp_1090));
                                        temp_1094 = (-(temp_214)) + (-(temp_1091));
                                        temp_1095 = (-(temp_216)) + (-(temp_1092));
                                        temp_1096 = clamp(fma(temp_182, (-(temp_1092)), fma(temp_179, (-(temp_1091)), temp_180 * (-(temp_1090)))), 0.0, 1.0);
                                        temp_1097 = inversesqrt(fma(temp_1095, temp_1095, fma(temp_1094, temp_1094, temp_1093 * temp_1093)));
                                        temp_1098 = temp_1093 * temp_1097;
                                        temp_1099 = temp_1094 * temp_1097;
                                        temp_1100 = temp_1095 * temp_1097;
                                        temp_1101 = clamp(fma((-(temp_1092)), temp_1100, fma((-(temp_1091)), temp_1099, temp_1090 * (-(temp_1098)))), 0.0, 1.0);
                                        temp_1102 = clamp(fma(temp_182, temp_1100, fma(temp_179, temp_1099, temp_180 * temp_1098)), 0.0, 1.0);
                                        temp_855 = 0.0;
                                        temp_856 = temp_1102;
                                        temp_857 = temp_1096;
                                        temp_861 = temp_1102;
                                        temp_862 = temp_903;
                                        temp_863 = temp_904;
                                        temp_864 = temp_905;
                                        temp_865 = 1.0;
                                        temp_866 = temp_789;
                                        temp_867 = temp_1096;
                                        temp_868 = temp_1101;
                                        temp_869 = 0.0;
                                        temp_883 = 1;
                                        temp_870 = temp_789;
                                        temp_871 = temp_1101;
                                        temp_884 = 1.0;
                                    }
                                }
                            }
                        }
                    }
                }
            }
            temp_1103 = temp_854;
            temp_1104 = temp_855;
            temp_1105 = temp_856;
            temp_1106 = temp_857;
            temp_1107 = temp_858;
            temp_1108 = temp_859;
            temp_1109 = temp_860;
            temp_1110 = temp_861;
            temp_1111 = floatBitsToInt(temp_862);
            temp_1112 = floatBitsToInt(temp_863);
            temp_1113 = temp_864;
            temp_1114 = floatBitsToInt(temp_865);
            temp_1115 = floatBitsToInt(temp_866);
            temp_1116 = temp_867;
            temp_1117 = floatBitsToInt(temp_868);
            temp_1118 = temp_869;
            temp_1119 = temp_883;
            temp_1120 = temp_870;
            temp_1121 = temp_871;
            temp_1122 = temp_884;
            temp_1123 = temp_885;
            temp_1124 = temp_886;
            temp_1125 = temp_872;
            temp_807 = temp_1103;
            temp_808 = temp_1104;
            temp_809 = temp_1105;
            temp_810 = temp_1106;
            temp_795 = temp_1109;
            temp_811 = temp_1110;
            temp_812 = temp_1111;
            temp_813 = temp_1112;
            temp_814 = temp_1113;
            temp_815 = temp_1114;
            temp_816 = temp_1115;
            temp_817 = temp_1116;
            temp_818 = temp_1117;
            temp_819 = temp_1118;
            temp_820 = temp_1120;
            temp_821 = temp_1121;
            temp_1126 = temp_1107;
            temp_1127 = temp_1108;
            temp_1128 = temp_1125;
            if (!(!((temp_1119 & 1) != 0)))
            {
                temp_1129 = temp_217 * temp_217;
                temp_1130 = fma(temp_217, 0.5, 0.5) * fma(temp_217, 0.5, 0.5) * 0.5;
                temp_1131 = (-(temp_1130)) + 1.0;
                temp_1132 = 1.0 / fma(temp_1131, temp_1106, temp_1130);
                temp_1133 = temp_851 ? floatBitsToInt(temp_782 * fma(temp_772, 0.800000012, 0.200000003)) : 0x3F800000;
                temp_1134 = max(0.0, temp_1132 * (1.0 / fma(temp_1131, temp_1120, temp_1130)) * 0.25);
                temp_1135 = temp_1122 * (fma(exp2(fma(temp_1121, -5.55472994, -6.98316002) * temp_1121), (-(temp_783)) + temp_784, temp_783) * (temp_1129 * (1.0 / max(fma(fma(temp_1129 * temp_1129, temp_1105, (-(temp_1105))), temp_1105, 1.0), 9.99999997E-07)) * (temp_1129 * (1.0 / max(fma(fma(temp_1129 * temp_1129, temp_1105, (-(temp_1105))), temp_1105, 1.0), 9.99999997E-07))) * 0.318309873 * temp_1134 * temp_1106) * (intBitsToFloat(temp_1133) * temp_1104));
                temp_1126 = floatBitsToInt(temp_1132);
                temp_1127 = floatBitsToInt(temp_1134);
                temp_873 = fma(temp_1123, temp_1135, temp_847);
                temp_874 = fma(temp_1124, temp_1135, temp_848);
                temp_875 = fma(temp_1103, temp_1135, temp_849);
                temp_1128 = temp_1133;
            }
            temp_1136 = temp_1126;
            temp_1137 = temp_1127;
            temp_1138 = temp_873;
            temp_1139 = temp_874;
            temp_1140 = temp_875;
            temp_1141 = temp_1128;
            temp_1142 = temp_825 + 1;
            temp_803 = temp_1142;
            temp_804 = floatBitsToInt(temp_1123);
            temp_805 = temp_1124;
            temp_806 = temp_1122;
            temp_793 = temp_1136;
            temp_794 = temp_1137;
            temp_822 = temp_1138;
            temp_823 = temp_1139;
            temp_824 = temp_1140;
            temp_796 = temp_1141;
            if (temp_1142 >= temp_786)
            {
                temp_1143 = true;
                if (temp_1143)
                {
                    break;
                }
            }
        }
        while (true);
        temp_1143 = false;
        temp_800 = temp_1138;
        temp_801 = temp_1139;
        temp_802 = temp_1140;
    }
    temp_1144 = temp_800;
    temp_1145 = temp_801;
    temp_1146 = temp_802;
    temp_1147 = log2(fp_c6.data[95].x);
    temp_1148 = sqrt(temp_25) * temp_28;
    temp_1149 = 1.0 / fp_c6.data[95].z;
    temp_1150 = 1.0 / (((-(temp_1147)) + log2(fp_c6.data[95].y)) * 0.693147182);
    temp_1151 = gl_FragCoord.y * fp_c3.data[18].w;
    temp_1152 = gl_FragCoord.x * fp_c3.data[18].z;
    temp_1153 = 1.0 / max(abs(temp_71), max(abs(temp_69), abs(temp_141)));
    temp_1154 = texture(fp_t_tcb_16, vec3(temp_1152 * fp_c6.data[96].x, temp_1151 * fp_c6.data[96].y, exp2(log2(abs(((-(temp_1147)) + log2(min(max((-(temp_1148)), fp_c6.data[95].x), fp_c6.data[95].y))) * 0.693147182 * temp_1150)) * temp_1149) * fp_c6.data[96].z)).x;
    temp_1155 = textureLod(fp_t_tcb_26, vec3(temp_69 * temp_1153, temp_141 * temp_1153, temp_71 * (-(temp_1153))), temp_217 * fp_c6.data[97].x).xyzw;
    temp_1156 = fma(temp_32, 0.0500000007, 0.899999976) * fma(temp_32, 0.0500000007, 0.899999976) * (fma(temp_32, 0.0500000007, 0.899999976) * fma(temp_32, 0.0500000007, 0.899999976));
    temp_1157 = clamp(0.0 + min(temp_1156 * fma(temp_1156, 1.89499998, -0.168799996), fma(temp_789, fma(temp_789, fma(temp_789, -5.06899977, 8.40400028), -4.85300016), 0.9903)), 0.0, 1.0);
    temp_1158 = fma(fp_c6.data[94].z, fp_c3.data[0].z, fma(fp_c6.data[94].x, fp_c3.data[0].x, fp_c6.data[94].y * fp_c3.data[0].y));
    temp_1159 = fma(fp_c6.data[94].z, fp_c3.data[1].z, fma(fp_c6.data[94].x, fp_c3.data[1].x, fp_c6.data[94].y * fp_c3.data[1].y));
    temp_1160 = fma(fp_c6.data[94].z, fp_c3.data[2].z, fma(fp_c6.data[94].x, fp_c3.data[2].x, fp_c6.data[94].y * fp_c3.data[2].y));
    temp_1161 = fma(min(fma(in_attr14.z, 0.032271646, fma(in_attr14.x, 0.0843181387, in_attr14.y * 0.165476814)) * (1.0 / uintBitsToFloat(fp_s2.data[35])), 1.0) + -1.0, fp_c6.data[68].x, 1.0);
    temp_1162 = clamp((temp_1154 + max(0.0, (-(temp_1148)) + (-(fp_c6.data[95].y)))) * (1.0 / (-(temp_1148))), 0.0, 1.0);
    if (!(0.0 != fp_c6.data[101].z))
    {
        temp_1163 = log2(abs((-(clamp(fma(sqrt(temp_25), fp_c6.data[100].x, (-(fp_c6.data[100].y))), 0.0, 1.0))) + 1.0));
        temp_1164 = clamp(fma(fma(temp_28, temp_1160, fma(temp_27, temp_1158, temp_26 * temp_1159)), -0.5, 0.5), 0.0, 1.0);
        temp_1165 = texture(fp_t_tcb_28, vec2(fma(sqrt((-(temp_1164)) + 1.0) * 0.636619747, (-(fma(temp_1164, fma(temp_1164, fma(temp_1164, -0.0187292993, 0.0742609948), -0.212114394), 1.57072878))), 1.0), fma(fma(exp2(temp_1163 * fp_c6.data[102].y), (-(fp_c6.data[102].w)) + 1.0, fp_c6.data[102].w), 0.5, 0.5))).xyz;
        temp_1166 = clamp(((-(exp2(temp_1163 * fp_c6.data[102].x))) + 1.0) * fp_c6.data[102].z, 0.0, 1.0);
        temp_1167 = clamp(((-(exp2(log2(abs((-(clamp(fma(sqrt(temp_25), fp_c6.data[101].x, (-(fp_c6.data[101].y))), 0.0, 1.0))) + 1.0)) * fp_c6.data[103].x))) + 1.0) * fma((-(exp2(log2(abs(clamp(0.0 + (-(temp_26)), 0.0, 1.0))) * fp_c6.data[103].z))), fp_c6.data[103].w, 1.0) * fp_c6.data[104].w, 0.0, 1.0);
        temp_1168 = (-(temp_1167)) + 1.0;
        temp_1169 = temp_1166 * temp_1168;
        temp_1170 = fma(temp_1165.x, temp_1169, temp_1167 * fp_c6.data[104].x);
        temp_1171 = fma(temp_1165.y, temp_1169, temp_1167 * fp_c6.data[104].y);
        temp_1172 = fma(temp_1165.z, temp_1169, temp_1167 * fp_c6.data[104].z);
        temp_1173 = temp_1162 * fma((-((-(temp_1166)) + 1.0)), temp_1168, 1.0);
    }
    else
    {
        temp_1174 = fma((-(temp_1159)) + (-(fp_c3.data[1].y)), fp_c6.data[100].z, temp_1159);
        temp_1175 = fma((-(temp_1158)) + (-(fp_c3.data[0].y)), fp_c6.data[100].z, temp_1158);
        temp_1176 = fma((-(temp_1160)) + (-(fp_c3.data[2].y)), fp_c6.data[100].z, temp_1160);
        temp_1177 = inversesqrt(fma(temp_1176, temp_1176, fma(temp_1175, temp_1175, temp_1174 * temp_1174)));
        temp_1178 = fma(temp_28, temp_1176 * temp_1177, fma(temp_27, temp_1175 * temp_1177, temp_26 * (temp_1174 * temp_1177)));
        temp_1179 = clamp(fma(temp_1178, -0.5, 0.5), 0.0, 1.0);
        temp_1180 = texture(fp_t_tcb_28, vec2(fma(sqrt((-(temp_1179)) + 1.0) * 0.636619747, (-(fma(temp_1179, fma(temp_1179, fma(temp_1179, -0.0187292993, 0.0742609948), -0.212114394), 1.57072878))), 1.0), fma(exp2(log2(abs(fma(clamp(0.0 + temp_215, 0.0, 1.0), 0.5, 0.5))) * fp_c6.data[102].y), 0.5, 0.5))).xyz;
        temp_1181 = 1.0 / fp_c6.data[100].x;
        temp_1182 = (1.0 + fp_c6.data[100].y) * temp_1181;
        temp_1183 = temp_1182 * exp2(exp2(log2(abs(1.0 / max(fp_c6.data[102].x, 0.100000001) * 30.0)) * 0.5) * log2(abs(max(0.0, fma((-(temp_1181)), fp_c6.data[100].y, sqrt(temp_25))) * (1.0 / temp_1182)))) * fma(fma(temp_1178, 0.5, 0.5), -1.0 + fp_c6.data[100].w, 1.0) * (fp_c6.data[102].z * 1.17647052);
        temp_1184 = exp2(temp_1183 * -0.000216404267);
        temp_1185 = temp_1162 * clamp(((-(exp2(log2(abs((-(clamp(fma(sqrt(temp_25), fp_c6.data[101].x, (-(fp_c6.data[101].y))), 0.0, 1.0))) + 1.0)) * fp_c6.data[103].x))) + 1.0) * fma((-(exp2(log2(abs(clamp(0.0 + (-(temp_26)), 0.0, 1.0))) * fp_c6.data[103].z))), fp_c6.data[103].w, 1.0) * fp_c6.data[104].w, 0.0, 1.0);
        temp_1186 = ((-(exp2(temp_1162 * (temp_1183 * -0.000150000007) * 1.44269502))) + 1.0) * 1.33333325;
        temp_1187 = 1.0 / min(max((-(temp_1184)) + 1.0, 9.99999975E-05), 1.0);
        temp_1188 = temp_1187 * temp_1186;
        temp_1189 = temp_1180.y * temp_1188;
        temp_1190 = temp_1180.x * temp_1188;
        temp_1191 = temp_1180.z * temp_1186 * temp_1187;
        temp_1192 = fma(temp_1185, (-(temp_1189)) + fp_c6.data[104].y, temp_1189);
        temp_1193 = fma(temp_1185, (-(temp_1190)) + fp_c6.data[104].x, temp_1190);
        temp_1194 = fma(temp_1185, (-(temp_1191)) + fp_c6.data[104].z, temp_1191);
        temp_1195 = fma(temp_1194, 0.114478, fma(temp_1193, 0.298911989, temp_1192 * 0.586610973));
        temp_1196 = temp_1184;
        temp_1197 = temp_1193;
        temp_1198 = temp_1192;
        temp_1199 = temp_1194;
        temp_1173 = fma((-(temp_1184)), (-(temp_1185)) + 1.0, 1.0);
        if (!(!(temp_1195 > 5.0)))
        {
            temp_1200 = temp_1195 + -5.0;
            temp_1201 = abs(temp_1200) > 1.0;
            if (!temp_1201)
            {
                temp_1196 = -0.0 + abs(temp_1200);
            }
            temp_1202 = temp_1196;
            temp_1203 = temp_1202;
            temp_1204 = temp_1202;
            if (temp_1201)
            {
                temp_1203 = 1.0 / abs(temp_1200);
            }
            temp_1205 = temp_1203;
            if (temp_1201)
            {
                temp_1204 = temp_1205;
            }
            temp_1206 = temp_1204;
            temp_1207 = temp_1206 * temp_1206;
            temp_1208 = fma(temp_1207 * fma(temp_1207, fma(temp_1207, -0.823362947, -5.67486715), -6.5655551) * temp_1206, 1.0 / fma(temp_1207, fma(temp_1207, temp_1207 + 11.3353882, 28.8424683), 19.6966705), temp_1206);
            temp_1209 = floatBitsToInt(temp_1208);
            if (temp_1201)
            {
                temp_1209 = floatBitsToInt((-(temp_1208)) + 1.57079637);
            }
            temp_1210 = temp_1209;
            temp_1211 = intBitsToFloat(temp_1210);
            if (!(!(abs(temp_1200) <= intBitsToFloat(0x7F800000))))
            {
                temp_1211 = intBitsToFloat(floatBitsToInt(temp_1200) & 0x80000000 | temp_1210);
            }
            temp_1212 = temp_1211;
            temp_1213 = (temp_1212 + 5.0) * (1.0 / temp_1195);
            temp_1197 = temp_1193 * temp_1213;
            temp_1198 = temp_1192 * temp_1213;
            temp_1199 = temp_1194 * temp_1213;
        }
        temp_1214 = temp_1197;
        temp_1215 = temp_1198;
        temp_1216 = temp_1199;
        temp_1170 = temp_1214;
        temp_1171 = temp_1215;
        temp_1172 = temp_1216;
    }
    temp_1217 = temp_1170;
    temp_1218 = temp_1171;
    temp_1219 = temp_1172;
    temp_1220 = temp_1173;
    temp_1221 = fma(fp_c4.data[4].z, fp_c3.data[2].z, fma(fp_c4.data[4].x, fp_c3.data[2].x, fp_c4.data[4].y * fp_c3.data[2].y)) + fp_c3.data[2].w + fma(in_attr3.z, fp_c3.data[2].z, fma(in_attr3.x, fp_c3.data[2].x, in_attr3.y * fp_c3.data[2].y));
    temp_1222 = clamp(0.0 + temp_1152, 0.0, 1.0) * fp_c6.data[96].x;
    temp_1223 = clamp(0.0 + temp_1151, 0.0, 1.0) * fp_c6.data[96].y;
    temp_1224 = exp2(log2(abs(((-(temp_1147)) + log2(min(max((-(temp_1221)), fp_c6.data[95].x), fp_c6.data[95].y))) * 0.693147182 * temp_1150)) * temp_1149) * fp_c6.data[96].z;
    temp_1225 = texture(fp_t_tcb_14, vec3(temp_1222, temp_1223, temp_1224)).xyz;
    temp_1226 = temp_1225.y;
    temp_1227 = texture(fp_t_tcb_12, vec3(temp_1222, temp_1223, temp_1224)).xyz;
    temp_1228 = texture(fp_t_tcb_1C, vec2(temp_1152, temp_1151)).xyzw;
    temp_1229 = temp_1228.w;
    temp_1230 = temp_782 * temp_772 * fp_c7.data[2].y;
    temp_1231 = temp_19 != 0.0;
    temp_1232 = exp2(log2(abs(temp_1155.w)) * fp_c3.data[64].y);
    temp_1233 = fma(temp_783, (-(temp_1157)) + clamp(fma(temp_789, fma(temp_789, 0.193900004, fma(temp_1156, 1.40400004, -0.522800028)), fma(temp_1156, fma(temp_1156, fma(temp_1156, 2.66100001, -3.60299993), 1.699), 0.604499996)), 0.0, 1.0), temp_784 * temp_1157) * (temp_1232 * fp_c3.data[64].x);
    temp_1234 = clamp(temp_1221 * (-(1.0 / fp_c6.data[95].x)), 0.0, 1.0);
    temp_1235 = fma(fma(temp_192, temp_189, temp_213), fp_c5.data[26].z, fma(temp_1161, temp_1155.x * temp_1233 * temp_1230, temp_1144));
    temp_1236 = fma(fma(temp_192, temp_147 * fp_c5.data[8].y, temp_213), fp_c5.data[26].z, fma(temp_1161, temp_1155.y * temp_1233 * temp_1230, temp_1145));
    temp_1237 = fma(fma(temp_192, temp_146.z * fp_c5.data[8].z, temp_213), fp_c5.data[26].z, fma(temp_1161, temp_1155.z * temp_1233 * temp_1230, temp_1146));
    temp_1238 = fma((-(temp_1235)) + temp_1217, temp_1220, temp_1235);
    temp_1239 = fma((-(temp_1236)) + temp_1218, temp_1220, temp_1236);
    temp_1240 = fma((-(temp_1237)) + temp_1219, temp_1220, temp_1237);
    temp_1241 = temp_1226;
    temp_1242 = temp_1232;
    if (!temp_1231)
    {
        temp_1241 = temp_1239 * 0.586610973;
    }
    temp_1243 = temp_1241;
    temp_1244 = temp_1243;
    if (!temp_1231)
    {
        temp_1244 = fma(temp_1238, 0.298911989, temp_1243);
    }
    temp_1245 = temp_1244;
    temp_1246 = temp_1245;
    if (!temp_1231)
    {
        temp_1242 = fma(temp_1240, 0.114478, temp_1245);
    }
    temp_1247 = temp_1242;
    if (temp_1231)
    {
        temp_1246 = 1.0;
    }
    temp_1248 = temp_1246;
    temp_1249 = temp_1248;
    if (!temp_1231)
    {
        temp_1249 = (-(clamp(temp_1247 * 0.100000001, 0.0, 1.0))) + 1.0;
    }
    temp_1250 = temp_1249;
    out_attr0.x = fma(fma((-(temp_1238)) + fma(temp_1238, exp2((-(temp_1225.x * temp_1234))), temp_1227.x * temp_1234), temp_1250, temp_1238), temp_1229, temp_1228.x);
    out_attr0.y = fma(fma((-(temp_1239)) + fma(temp_1239, exp2((-(temp_1226 * temp_1234))), temp_1227.y * temp_1234), temp_1250, temp_1239), temp_1229, temp_1228.y);
    out_attr0.z = fma(fma((-(temp_1240)) + fma(temp_1240, exp2((-(temp_1225.z * temp_1234))), temp_1227.z * temp_1234), temp_1250, temp_1240), temp_1229, temp_1228.z);
    out_attr0.w = fp_c5.data[26].w * fp_c4.data[6].x;
    return;
}
