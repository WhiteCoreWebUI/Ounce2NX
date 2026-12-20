// Replacement for Zelda's pixel shader 123791e9c359b8f3, one of the Model shaders with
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
    precise vec4 temp_32;
    precise float temp_33;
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
    precise float temp_60;
    precise float temp_61;
    precise float temp_62;
    precise float temp_63;
    precise float temp_64;
    precise float temp_65;
    precise float temp_66;
    precise float temp_67;
    bool temp_68;
    precise float temp_69;
    precise float temp_70;
    bool temp_71;
    int temp_72;
    int temp_73;
    bool temp_74;
    precise float temp_75;
    precise float temp_76;
    precise float temp_77;
    bool temp_78;
    int temp_79;
    int temp_80;
    int temp_81;
    bool temp_82;
    int temp_83;
    precise float temp_84;
    bool temp_85;
    int temp_86;
    precise float temp_87;
    precise float temp_88;
    precise float temp_89;
    precise float temp_90;
    precise float temp_91;
    precise float temp_92;
    precise float temp_93;
    precise float temp_94;
    int temp_95;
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
    int temp_116;
    int temp_117;
    precise float temp_118;
    precise float temp_119;
    precise float temp_120;
    int temp_121;
    int temp_122;
    precise float temp_123;
    precise float temp_124;
    precise float temp_125;
    precise float temp_126;
    int temp_127;
    int temp_128;
    precise float temp_129;
    precise float temp_130;
    int temp_131;
    int temp_132;
    int temp_133;
    int temp_134;
    int temp_135;
    int temp_136;
    precise float temp_137;
    precise float temp_138;
    precise float temp_139;
    precise float temp_140;
    precise float temp_141;
    precise vec3 temp_142;
    precise float temp_143;
    precise float temp_144;
    precise vec3 temp_145;
    precise float temp_146;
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
    bool temp_199;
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
    int temp_216;
    int temp_217;
    int temp_218;
    int temp_219;
    int temp_220;
    int temp_221;
    int temp_222;
    int temp_223;
    precise float temp_224;
    int temp_225;
    precise float temp_226;
    precise float temp_227;
    bool temp_228;
    precise float temp_229;
    precise float temp_230;
    precise float temp_231;
    precise float temp_232;
    precise float temp_233;
    precise float temp_234;
    precise float temp_235;
    precise float temp_236;
    int temp_237;
    precise float temp_238;
    precise float temp_239;
    precise float temp_240;
    precise float temp_241;
    int temp_242;
    int temp_243;
    int temp_244;
    int temp_245;
    int temp_246;
    int temp_247;
    precise float temp_248;
    int temp_249;
    int temp_250;
    precise float temp_251;
    precise float temp_252;
    precise float temp_253;
    int temp_254;
    precise float temp_255;
    int temp_256;
    int temp_257;
    bool temp_258;
    bool temp_259;
    bool temp_260;
    precise float temp_261;
    bool temp_262;
    precise float temp_263;
    precise float temp_264;
    precise float temp_265;
    precise float temp_266;
    precise float temp_267;
    int temp_268;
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
    bool temp_287;
    precise float temp_288;
    precise float temp_289;
    precise float temp_290;
    int temp_291;
    precise float temp_292;
    int temp_293;
    precise float temp_294;
    int temp_295;
    int temp_296;
    bool temp_297;
    bool temp_298;
    bool temp_299;
    bool temp_300;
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
    precise float temp_312;
    precise float temp_313;
    precise float temp_314;
    precise float temp_315;
    precise float temp_316;
    int temp_317;
    precise float temp_318;
    precise float temp_319;
    bool temp_320;
    precise float temp_321;
    bool temp_322;
    precise float temp_323;
    precise float temp_324;
    bool temp_325;
    precise float temp_326;
    precise float temp_327;
    precise float temp_328;
    int temp_329;
    bool temp_330;
    bool temp_331;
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
    precise float temp_342;
    precise float temp_343;
    precise float temp_344;
    precise float temp_345;
    precise float temp_346;
    int temp_347;
    int temp_348;
    int temp_349;
    int temp_350;
    bool temp_351;
    precise float temp_352;
    int temp_353;
    precise float temp_354;
    int temp_355;
    int temp_356;
    int temp_357;
    int temp_358;
    int temp_359;
    int temp_360;
    int temp_361;
    bool temp_362;
    int temp_363;
    precise float temp_364;
    int temp_365;
    bool temp_366;
    precise float temp_367;
    int temp_368;
    int temp_369;
    int temp_370;
    int temp_371;
    int temp_372;
    int temp_373;
    int temp_374;
    bool temp_375;
    int temp_376;
    int temp_377;
    precise float temp_378;
    int temp_379;
    int temp_380;
    int temp_381;
    int temp_382;
    int temp_383;
    precise float temp_384;
    int temp_385;
    int temp_386;
    int temp_387;
    int temp_388;
    int temp_389;
    precise float temp_390;
    precise float temp_391;
    int temp_392;
    precise float temp_393;
    bool temp_394;
    precise float temp_395;
    precise float temp_396;
    precise float temp_397;
    int temp_398;
    int temp_399;
    int temp_400;
    int temp_401;
    int temp_402;
    precise float temp_403;
    int temp_404;
    int temp_405;
    precise float temp_406;
    precise float temp_407;
    precise float temp_408;
    int temp_409;
    int temp_410;
    int temp_411;
    int temp_412;
    int temp_413;
    int temp_414;
    int temp_415;
    int temp_416;
    bool temp_417;
    int temp_418;
    int temp_419;
    int temp_420;
    int temp_421;
    int temp_422;
    precise float temp_423;
    int temp_424;
    int temp_425;
    precise float temp_426;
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
    int temp_449;
    precise float temp_450;
    int temp_451;
    int temp_452;
    precise float temp_453;
    precise float temp_454;
    precise float temp_455;
    int temp_456;
    int temp_457;
    int temp_458;
    int temp_459;
    int temp_460;
    int temp_461;
    int temp_462;
    bool temp_463;
    int temp_464;
    int temp_465;
    int temp_466;
    int temp_467;
    int temp_468;
    precise float temp_469;
    int temp_470;
    int temp_471;
    precise float temp_472;
    int temp_473;
    precise float temp_474;
    int temp_475;
    int temp_476;
    int temp_477;
    precise float temp_478;
    int temp_479;
    precise float temp_480;
    precise float temp_481;
    precise float temp_482;
    precise float temp_483;
    precise float temp_484;
    precise float temp_485;
    precise float temp_486;
    precise float temp_487;
    int temp_488;
    int temp_489;
    int temp_490;
    int temp_491;
    int temp_492;
    int temp_493;
    int temp_494;
    int temp_495;
    int temp_496;
    precise float temp_497;
    precise float temp_498;
    precise float temp_499;
    precise float temp_500;
    precise float temp_501;
    bool temp_502;
    bool temp_503;
    int temp_504;
    bool temp_505;
    bool temp_506;
    precise float temp_507;
    precise float temp_508;
    int temp_509;
    int temp_510;
    int temp_511;
    int temp_512;
    bool temp_513;
    int temp_514;
    int temp_515;
    int temp_516;
    int temp_517;
    bool temp_518;
    bool temp_519;
    uint temp_520;
    precise float temp_521;
    uint temp_522;
    precise float temp_523;
    bool temp_524;
    bool temp_525;
    precise float temp_526;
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
    int temp_546;
    int temp_547;
    int temp_548;
    int temp_549;
    int temp_550;
    int temp_551;
    int temp_552;
    bool temp_553;
    bool temp_554;
    precise float temp_555;
    bool temp_556;
    bool temp_557;
    bool temp_558;
    precise float temp_559;
    precise float temp_560;
    uint temp_561;
    precise float temp_562;
    bool temp_563;
    bool temp_564;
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
    precise float temp_585;
    precise float temp_586;
    bool temp_587;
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
    precise float temp_710;
    bool temp_711;
    int temp_712;
    int temp_713;
    int temp_714;
    int temp_715;
    int temp_716;
    int temp_717;
    int temp_718;
    bool temp_719;
    int temp_720;
    int temp_721;
    int temp_722;
    int temp_723;
    int temp_724;
    int temp_725;
    precise float temp_726;
    int temp_727;
    int temp_728;
    int temp_729;
    int temp_730;
    int temp_731;
    int temp_732;
    int temp_733;
    int temp_734;
    bool temp_735;
    int temp_736;
    int temp_737;
    int temp_738;
    int temp_739;
    int temp_740;
    precise float temp_741;
    int temp_742;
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
    precise float temp_765;
    int temp_766;
    precise float temp_767;
    int temp_768;
    bool temp_769;
    precise float temp_770;
    precise float temp_771;
    int temp_772;
    int temp_773;
    int temp_774;
    int temp_775;
    int temp_776;
    precise float temp_777;
    precise float temp_778;
    int temp_779;
    int temp_780;
    int temp_781;
    int temp_782;
    int temp_783;
    precise float temp_784;
    precise float temp_785;
    precise float temp_786;
    precise float temp_787;
    int temp_788;
    precise float temp_789;
    precise float temp_790;
    precise float temp_791;
    precise float temp_792;
    precise float temp_793;
    int temp_794;
    bool temp_795;
    precise float temp_796;
    precise float temp_797;
    precise float temp_798;
    precise float temp_799;
    int temp_800;
    int temp_801;
    int temp_802;
    int temp_803;
    int temp_804;
    precise float temp_805;
    precise float temp_806;
    precise float temp_807;
    precise float temp_808;
    precise float temp_809;
    precise float temp_810;
    int temp_811;
    precise float temp_812;
    precise float temp_813;
    precise float temp_814;
    precise float temp_815;
    precise float temp_816;
    precise float temp_817;
    precise float temp_818;
    precise float temp_819;
    precise float temp_820;
    int temp_821;
    int temp_822;
    int temp_823;
    precise float temp_824;
    int temp_825;
    int temp_826;
    int temp_827;
    precise float temp_828;
    precise float temp_829;
    precise float temp_830;
    precise float temp_831;
    precise float temp_832;
    int temp_833;
    int temp_834;
    precise float temp_835;
    precise float temp_836;
    precise float temp_837;
    precise float temp_838;
    precise float temp_839;
    precise float temp_840;
    precise float temp_841;
    precise float temp_842;
    int temp_843;
    int temp_844;
    int temp_845;
    precise float temp_846;
    int temp_847;
    int temp_848;
    int temp_849;
    precise float temp_850;
    int temp_851;
    int temp_852;
    int temp_853;
    precise float temp_854;
    precise float temp_855;
    precise float temp_856;
    precise float temp_857;
    precise float temp_858;
    int temp_859;
    bool temp_860;
    precise float temp_861;
    precise float temp_862;
    int temp_863;
    precise float temp_864;
    int temp_865;
    precise float temp_866;
    precise float temp_867;
    precise float temp_868;
    int temp_869;
    int temp_870;
    int temp_871;
    precise float temp_872;
    precise float temp_873;
    precise float temp_874;
    precise float temp_875;
    precise float temp_876;
    precise float temp_877;
    precise float temp_878;
    precise float temp_879;
    precise float temp_880;
    precise float temp_881;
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
    int temp_893;
    precise float temp_894;
    precise float temp_895;
    precise float temp_896;
    precise float temp_897;
    precise float temp_898;
    int temp_899;
    int temp_900;
    precise float temp_901;
    precise float temp_902;
    bool temp_903;
    precise float temp_904;
    precise float temp_905;
    precise float temp_906;
    precise float temp_907;
    precise float temp_908;
    int temp_909;
    precise float temp_910;
    precise float temp_911;
    int temp_912;
    int temp_913;
    int temp_914;
    int temp_915;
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
    int temp_935;
    int temp_936;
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
    bool temp_969;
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
    bool temp_981;
    precise float temp_982;
    precise float temp_983;
    precise float temp_984;
    precise float temp_985;
    precise float temp_986;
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
    int temp_999;
    int temp_1000;
    precise float temp_1001;
    bool temp_1002;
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
    precise float temp_1046;
    precise float temp_1047;
    precise float temp_1048;
    precise float temp_1049;
    precise float temp_1050;
    precise float temp_1051;
    int temp_1052;
    uint temp_1053;
    precise float temp_1054;
    bool temp_1055;
    bool temp_1056;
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
    precise float temp_1110;
    precise float temp_1111;
    int temp_1112;
    precise float temp_1113;
    precise float temp_1114;
    precise float temp_1115;
    int temp_1116;
    int temp_1117;
    int temp_1118;
    precise float temp_1119;
    int temp_1120;
    int temp_1121;
    int temp_1122;
    precise float temp_1123;
    int temp_1124;
    int temp_1125;
    int temp_1126;
    precise float temp_1127;
    int temp_1128;
    precise float temp_1129;
    precise float temp_1130;
    precise float temp_1131;
    precise float temp_1132;
    precise float temp_1133;
    precise float temp_1134;
    int temp_1135;
    int temp_1136;
    int temp_1137;
    int temp_1138;
    int temp_1139;
    int temp_1140;
    precise float temp_1141;
    precise float temp_1142;
    precise float temp_1143;
    precise float temp_1144;
    precise float temp_1145;
    precise float temp_1146;
    precise float temp_1147;
    precise float temp_1148;
    precise float temp_1149;
    int temp_1150;
    int temp_1151;
    int temp_1152;
    int temp_1153;
    precise float temp_1154;
    precise float temp_1155;
    precise float temp_1156;
    int temp_1157;
    int temp_1158;
    bool temp_1159;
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
    precise float temp_1170;
    precise vec4 temp_1171;
    precise float temp_1172;
    precise float temp_1173;
    precise float temp_1174;
    precise float temp_1175;
    precise float temp_1176;
    precise float temp_1177;
    precise float temp_1178;
    precise float temp_1179;
    precise float temp_1180;
    precise vec3 temp_1181;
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
    precise vec3 temp_1196;
    precise float temp_1197;
    precise float temp_1198;
    precise float temp_1199;
    precise float temp_1200;
    precise float temp_1201;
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
    bool temp_1214;
    precise float temp_1215;
    precise float temp_1216;
    precise float temp_1217;
    precise float temp_1218;
    precise float temp_1219;
    precise float temp_1220;
    precise float temp_1221;
    precise float temp_1222;
    bool temp_1223;
    precise float temp_1224;
    precise float temp_1225;
    precise float temp_1226;
    precise float temp_1227;
    precise float temp_1228;
    precise float temp_1229;
    precise float temp_1230;
    int temp_1231;
    int temp_1232;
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
    precise vec3 temp_1248;
    precise float temp_1249;
    precise vec3 temp_1250;
    precise vec4 temp_1251;
    precise float temp_1252;
    precise float temp_1253;
    bool temp_1254;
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
    precise float temp_1269;
    precise float temp_1270;
    precise float temp_1271;
    precise float temp_1272;
    precise float temp_1273;
    temp_1159 = false;
    temp_1056 = false;
    temp_1055 = false;
    temp_769 = false;
    temp_653 = false;
    temp_638 = false;
    temp_659 = false;
    temp_658 = false;
    temp_564 = false;
    temp_563 = false;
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
    temp_20 = in_attr3.y;
    temp_21 = fma(fp_c4.data[4].z, fp_c3.data[1].z, fma(fp_c4.data[4].x, fp_c3.data[1].x, fp_c4.data[4].y * fp_c3.data[1].y)) + fp_c3.data[1].w + fma(temp_10, fp_c3.data[1].z, fma(temp_9, fp_c3.data[1].x, temp_20 * fp_c3.data[1].y));
    temp_22 = fma(fp_c4.data[4].z, fp_c3.data[0].z, fma(fp_c4.data[4].x, fp_c3.data[0].x, fp_c4.data[4].y * fp_c3.data[0].y)) + fp_c3.data[0].w + fma(temp_10, fp_c3.data[0].z, fma(temp_9, fp_c3.data[0].x, temp_20 * fp_c3.data[0].y));
    temp_23 = fma(fp_c4.data[4].z, fp_c3.data[2].z, fma(fp_c4.data[4].x, fp_c3.data[2].x, fp_c4.data[4].y * fp_c3.data[2].y)) + fp_c3.data[2].w + fma(temp_10, fp_c3.data[2].z, fma(temp_9, fp_c3.data[2].x, temp_20 * fp_c3.data[2].y));
    temp_24 = fma(temp_23, temp_23, fma(temp_22, temp_22, temp_21 * temp_21));
    temp_25 = fma(clamp(sqrt(temp_24) * 0.25, 0.0, 1.0), -0.850000024, 0.850000024);
    temp_26 = fma((-(temp_25)), temp_25, 1.0) * fp_c5.data[18].x * fma(clamp(fma(sqrt(temp_24), -0.0769230798, 1.53846157), 0.0, 1.0), -0.909999967, 1.0) * (-(1.0 / (temp_23 * fp_c3.data[17].y)));
    temp_27 = fma(clamp(fma(sqrt(temp_24), 0.00714285718, -0.0714285746), 0.0, 1.0) * clamp(fma(sqrt(temp_24), 0.00714285718, -0.0714285746), 0.0, 1.0), -0.899999976, 1.0);
    temp_28 = min(max(fma(temp_13.x + temp_15.x, 2.0, -2.0), -1.0), 1.0) * temp_27;
    temp_29 = min(max(fma(temp_13.y + temp_15.y, 2.0, -2.0), -1.0), 1.0) * temp_27;
    temp_30 = temp_28 * temp_26;
    temp_31 = temp_29 * temp_26;
    temp_32 = textureGather(fp_t_tcb_2E, vec2(temp_11 + temp_30, temp_12 + temp_31), 0).xyzw;
    temp_33 = temp_20 + fp_c4.data[4].y;
    temp_34 = in_attr5.z;
    temp_35 = in_attr5.x;
    temp_36 = in_attr5.y;
    temp_37 = clamp(((-(temp_33 + -0.200000003)) + fp_c3.data[12].w) * 2.5, 0.0, 1.0);
    temp_38 = fma(fma(temp_37, -2.0, 3.0) * (temp_37 * temp_37), 0.399999976, 0.600000024);
    temp_39 = temp_17.y * temp_38;
    temp_40 = temp_17.x * temp_38;
    temp_41 = fma(temp_29, 1.00393701, -0.003937006);
    temp_42 = fma(temp_28, 1.00393701, -0.003937006);
    temp_43 = sqrt(clamp((-(fma(temp_40, temp_40, temp_39 * temp_39))) + 1.0, 0.0, 1.0));
    temp_44 = fma(temp_39, fp_c3.data[0].z, fma(temp_40, fp_c3.data[0].x, temp_43 * fp_c3.data[0].y));
    temp_45 = fma(temp_39, fp_c3.data[2].z, fma(temp_40, fp_c3.data[2].x, temp_43 * fp_c3.data[2].y));
    temp_46 = sqrt(clamp((-(fma(temp_42, temp_42, temp_41 * temp_41))) + 1.0, 0.0, 1.0));
    temp_47 = fma(temp_39, fp_c3.data[1].z, fma(temp_40, fp_c3.data[1].x, temp_43 * fp_c3.data[1].y));
    temp_48 = in_attr4.x * temp_41;
    temp_49 = fma(temp_47, temp_46, fma(temp_36, temp_42, temp_48 * fma(temp_35, temp_45, (-(temp_34 * temp_44)))));
    temp_50 = fma(temp_44, temp_46, fma(temp_35, temp_42, temp_48 * fma(temp_34, temp_47, (-(temp_36 * temp_45)))));
    temp_51 = fma(temp_45, temp_46, fma(temp_34, temp_42, temp_48 * fma(temp_36, temp_44, (-(temp_35 * temp_47)))));
    temp_52 = temp_22 * inversesqrt(temp_24);
    temp_53 = fma(temp_51, temp_51, fma(temp_50, temp_50, temp_49 * temp_49));
    temp_54 = temp_21 * inversesqrt(temp_24);
    temp_55 = temp_49 * inversesqrt(temp_53);
    temp_56 = temp_50 * inversesqrt(temp_53);
    temp_57 = temp_51 * inversesqrt(temp_53);
    temp_58 = temp_23 * inversesqrt(temp_24);
    temp_59 = fma(temp_58, temp_57, fma(temp_52, temp_56, temp_54 * temp_55));
    temp_60 = temp_59 + temp_59;
    temp_61 = fma(temp_55, (-(temp_60)), temp_54);
    temp_62 = fma(temp_56, (-(temp_60)), temp_52);
    temp_63 = fma(temp_57, (-(temp_60)), temp_58);
    temp_64 = temp_61 * fp_c3.data[13].y;
    temp_65 = min((-(temp_23)), temp_18.y);
    temp_66 = fma(temp_62, fp_c3.data[13].x, temp_64);
    temp_67 = fma(temp_63, fp_c3.data[11].z, fma(temp_62, fp_c3.data[11].x, temp_61 * fp_c3.data[11].y));
    temp_68 = temp_67 != 0.0;
    temp_69 = fma(temp_63, fp_c3.data[13].z, temp_66);
    temp_70 = temp_65 > max(temp_19, fp_c3.data[14].x) ? (-(temp_33)) + (temp_18.z + fp_c3.data[12].w) : 0.0;
    temp_71 = temp_70 > 0.0;
    temp_72 = floatBitsToInt(temp_64);
    temp_73 = floatBitsToInt(temp_53);
    temp_74 = (undef != 0);
    temp_75 = temp_65;
    temp_76 = temp_66;
    temp_77 = temp_70;
    if (!temp_68)
    {
        temp_78 = !(temp_69 < 0.0);
        temp_79 = temp_78 ? 0 : 1;
        temp_72 = temp_79;
        temp_73 = ~temp_79 + 1 + 1;
        temp_74 = temp_78;
    }
    temp_80 = temp_72;
    temp_81 = temp_73;
    temp_82 = temp_74;
    temp_83 = temp_81;
    temp_84 = intBitsToFloat(temp_80);
    temp_85 = temp_82;
    if (!(temp_69 > 0.0 || temp_68))
    {
        temp_83 = ~temp_80 + 1;
    }
    temp_86 = temp_83;
    temp_87 = intBitsToFloat(temp_86);
    if (!temp_71)
    {
        temp_84 = fp_c6.data[5].x;
    }
    temp_88 = temp_84;
    temp_89 = temp_88;
    if (!temp_68)
    {
        temp_75 = float(temp_86);
    }
    temp_90 = temp_75;
    if (!temp_71)
    {
        temp_76 = fp_c6.data[5].y;
        temp_87 = fp_c6.data[5].z;
    }
    temp_91 = temp_76;
    temp_92 = temp_87;
    temp_93 = temp_91;
    temp_94 = temp_92;
    if (!(!temp_71))
    {
        temp_95 = int(trunc(min(max(0.0, temp_18.w), 4.5999999))) << 5;
        temp_96 = temp_70 * (1.0 / (-(fp_c6.data[23].y))) * fp_c6.data[(int(uint(temp_95) >> 4)) + 46].x;
        temp_97 = exp2(temp_96 * (-(fp_c6.data[(int(uint(temp_95) >> 4)) + 45].z)));
        temp_77 = temp_97;
        temp_89 = exp2(temp_96 * (-(fp_c6.data[(int(uint(temp_95) >> 4)) + 45].x))) * fp_c6.data[5].x;
        temp_93 = exp2(temp_96 * (-(fp_c6.data[(int(uint(temp_95) >> 4)) + 45].y))) * fp_c6.data[5].y;
        temp_94 = temp_97 * fp_c6.data[5].z;
    }
    temp_98 = temp_77;
    temp_99 = temp_89;
    temp_100 = temp_93;
    temp_101 = temp_94;
    temp_102 = temp_98;
    if (!temp_68)
    {
        temp_102 = temp_90 * 1.57079637;
    }
    temp_103 = temp_102;
    temp_104 = temp_103;
    if (!(!temp_68))
    {
        temp_105 = min(abs(temp_67), abs(temp_69)) * (1.0 / max(abs(temp_67), abs(temp_69)));
        temp_106 = temp_105 * temp_105;
        temp_107 = fma(temp_105, temp_106 * fma(temp_106, fma(temp_106, -0.0464964733, 0.159314215), -0.327622771), temp_105);
        temp_108 = temp_107;
        if (abs(temp_69) > abs(temp_67))
        {
            temp_108 = (-(temp_107)) + 1.57079637;
        }
        temp_109 = temp_108;
        temp_110 = temp_109;
        if (!(!(temp_67 < 0.0)))
        {
            temp_110 = (-(temp_109)) + 3.14159274;
        }
        temp_111 = temp_110;
        temp_104 = !(!(temp_69 < 0.0)) ? (-(temp_111)) : temp_111;
    }
    temp_112 = temp_104;
    temp_113 = fma(temp_112, 0.159154937, 1.0);
    temp_114 = fma(temp_45, temp_57, fma(temp_44, temp_56, temp_47 * temp_55));
    temp_115 = fma(temp_112, 0.159154937, 0.5);
    temp_117 = Shuffle(floatBitsToInt(temp_115), 0, 0x1C03, temp_116);
    temp_118 = temp_113 + (-(floor(temp_113)));
    temp_119 = clamp((temp_23 + fma(min(min(temp_32.x, temp_32.y), min(temp_32.z, temp_32.w)), fp_c3.data[16].x, fp_c3.data[14].x)) * fp_c5.data[18].y, 0.0, 1.0);
    temp_120 = fma((-(temp_57)), temp_114, temp_45) * 0.300000012;
    temp_122 = Shuffle(floatBitsToInt(temp_118), 0, 0x1C03, temp_121);
    temp_123 = fma((-(temp_56)), temp_114, temp_44) * 0.300000012;
    temp_124 = fma(fma(temp_30, temp_119, temp_11), 0.5, 0.5);
    temp_125 = fma(fma(temp_31, temp_119, temp_12), 0.5, 0.5);
    temp_126 = Helper_SwizzleAdd(intBitsToFloat(temp_117), temp_115, 235);
    temp_128 = Shuffle(floatBitsToInt(temp_126), 1, 0x1C03, temp_127);
    temp_129 = Helper_SwizzleAdd(intBitsToFloat(temp_122), temp_118, 235);
    temp_130 = fma((-(temp_55)), temp_114, temp_47) * 0.300000012;
    temp_132 = Shuffle(floatBitsToInt(temp_126), 2, 0x1C03, temp_131);
    temp_134 = Shuffle(floatBitsToInt(temp_129), 1, 0x1C03, temp_133);
    temp_136 = Shuffle(floatBitsToInt(temp_129), 2, 0x1C03, temp_135);
    temp_137 = temp_33 + fma(temp_120, fp_c3.data[12].z, fma(temp_123, fp_c3.data[12].x, temp_130 * fp_c3.data[12].y));
    temp_138 = temp_14 + fma(temp_120, fp_c3.data[11].z, fma(temp_123, fp_c3.data[11].x, temp_130 * fp_c3.data[11].y));
    temp_139 = temp_16 + fma(temp_120, fp_c3.data[13].z, fma(temp_123, fp_c3.data[13].x, temp_130 * fp_c3.data[13].y));
    temp_140 = fma(temp_63, fp_c3.data[12].z, fma(temp_62, fp_c3.data[12].x, temp_61 * fp_c3.data[12].y));
    temp_141 = 1.0 / (fma(temp_139, fp_c3.data[0x31A].z, fma(temp_138, fp_c3.data[0x31A].x, temp_137 * fp_c3.data[0x31A].y)) + fp_c3.data[0x31A].w);
    temp_142 = textureGather(fp_t_tcb_2E, vec2(fma(0.25, fp_c3.data[18].z, temp_11), fma(0.25, fp_c3.data[18].w, temp_12)), 0).xzw;
    temp_143 = texture(fp_t_tcb_A, vec2(!(!(abs(intBitsToFloat(temp_128)) + abs(intBitsToFloat(temp_132)) + -9.99999975E-05 < abs(intBitsToFloat(temp_134)) + abs(intBitsToFloat(temp_136)))) ? temp_115 : 0.0, fma(temp_140, 0.5, 0.5))).x;
    temp_144 = texture(fp_t_tcb_2A, vec2((fma(temp_139, fp_c3.data[0x317].z, fma(temp_138, fp_c3.data[0x317].x, temp_137 * fp_c3.data[0x317].y)) + fp_c3.data[0x317].w) * temp_141, (fma(temp_139, fp_c3.data[0x318].z, fma(temp_138, fp_c3.data[0x318].x, temp_137 * fp_c3.data[0x318].y)) + fp_c3.data[0x318].w) * temp_141)).x;
    temp_145 = texture(fp_t_tcb_2C, vec2(abs(temp_124 + (-(floor(temp_124))) + -0.5) * 2.0, abs(temp_125 + (-(floor(temp_125))) + -0.5) * 2.0)).xyz;
    temp_146 = temp_145.y;
    temp_147 = fma(fp_c3.data[7].z, 0.5, temp_11 + -0.5);
    temp_148 = fp_c3.data[17].x * -2.0;
    temp_149 = fma(fp_c3.data[8].z, -0.5, temp_12 + -0.5);
    temp_150 = fp_c3.data[17].y * 2.0;
    temp_151 = temp_148 * temp_147;
    temp_152 = temp_150 * temp_149;
    temp_153 = temp_21 + temp_130;
    temp_154 = temp_22 + temp_123;
    temp_155 = temp_23 + temp_120;
    temp_156 = fma(temp_142.z, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_157 = fma(temp_142.y, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_158 = fma(temp_142.x, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_159 = temp_151 * (-(temp_156));
    temp_160 = temp_152 * (-(temp_156));
    temp_161 = temp_156 + (-(temp_157));
    temp_162 = temp_156 + (-(temp_158));
    temp_163 = fma(temp_151, (-(temp_158)), (-(temp_159)));
    temp_164 = fma(temp_148 * (temp_147 + fp_c3.data[18].z), (-(temp_157)), (-(temp_159)));
    temp_165 = fma(temp_152, (-(temp_157)), (-(temp_160)));
    temp_166 = fma(temp_150 * (temp_149 + fp_c3.data[18].w), (-(temp_158)), (-(temp_160)));
    temp_167 = in_attr12.x;
    temp_168 = fma(temp_164, temp_162, (-(temp_161 * temp_163)));
    temp_169 = fma(temp_161, temp_166, (-(temp_165 * temp_162)));
    temp_170 = fma(temp_165, temp_163, (-(temp_164 * temp_166)));
    temp_171 = inversesqrt(fma(temp_170, temp_170, fma(temp_169, temp_169, temp_168 * temp_168)));
    temp_172 = temp_168 * temp_171;
    temp_173 = temp_169 * temp_171;
    temp_174 = temp_170 * temp_171;
    temp_175 = fma(temp_57, fp_c3.data[11].z, fma(temp_56, fp_c3.data[11].x, temp_55 * fp_c3.data[11].y));
    temp_176 = fma(temp_57, fp_c3.data[12].z, fma(temp_56, fp_c3.data[12].x, temp_55 * fp_c3.data[12].y));
    temp_177 = fma(temp_174, fp_c3.data[11].z, fma(temp_173, fp_c3.data[11].x, temp_172 * fp_c3.data[11].y)) + (-(temp_175));
    temp_178 = fma(temp_174, fp_c3.data[12].z, fma(temp_173, fp_c3.data[12].x, temp_172 * fp_c3.data[12].y)) + (-(temp_176));
    temp_179 = fma(temp_57, fp_c3.data[13].z, fma(temp_56, fp_c3.data[13].x, temp_55 * fp_c3.data[13].y));
    temp_180 = fma(temp_177, fp_c6.data[67].w, temp_175);
    temp_181 = fma(temp_174, fp_c3.data[13].z, fma(temp_173, fp_c3.data[13].x, temp_172 * fp_c3.data[13].y)) + (-(temp_179));
    temp_182 = fma(temp_178, fp_c6.data[67].w, temp_176);
    temp_183 = fma(temp_181, fp_c6.data[67].w, temp_179);
    temp_184 = fma(clamp((clamp(0.0 + temp_59, 0.0, 1.0) + (-(fp_c5.data[14].y))) * (1.0 / (fp_c5.data[14].x + (-(fp_c5.data[14].y)))), 0.0, 1.0), fp_c5.data[18].z + -1.0, 1.0);
    temp_185 = temp_145.x * fp_c5.data[8].x;
    temp_186 = fma((-(temp_23)), fp_c6.data[66].z, 1.0) * fma(exp2(log2(abs(clamp(fma((-(fma(temp_181, fp_c6.data[112].w, temp_179))), fp_c6.data[23].z, fma((-(fma(temp_178, fp_c6.data[112].w, temp_176))), fp_c6.data[23].y, (-(fma(temp_177, fp_c6.data[112].w, temp_175) * fp_c6.data[23].x)))), 0.0, 1.0))) * fp_c6.data[112].z), (-(fp_c6.data[112].x)) + fp_c6.data[112].y, fp_c6.data[112].x);
    temp_187 = temp_167 * fma(clamp(fma(temp_140, -50.0, 0.5), 0.0, 1.0), 0.949999988, 0.0500000007) * fp_c5.data[19].w;
    temp_188 = fma(fma(temp_172 + (-(temp_55)), fp_c6.data[112].w, temp_55), temp_186, temp_21);
    temp_189 = fma(fma(temp_173 + (-(temp_56)), fp_c6.data[112].w, temp_56), temp_186, temp_22);
    temp_190 = fma(exp2(log2(abs(clamp(fma((-(temp_183)), fp_c6.data[23].z, fma((-(temp_182)), fp_c6.data[23].y, (-(temp_180 * fp_c6.data[23].x)))), 0.0, 1.0))) * fp_c6.data[67].z), (-(fp_c6.data[67].x)) + fp_c6.data[67].y, fp_c6.data[67].x);
    temp_191 = fma(fma(temp_174 + (-(temp_57)), fp_c6.data[112].w, temp_57), temp_186, temp_23);
    temp_192 = fma(temp_180, temp_190, temp_14);
    temp_193 = fma(temp_182, temp_190, temp_33);
    temp_194 = fma(temp_183, temp_190, temp_16);
    temp_195 = fma(temp_191, fp_c3.data[0x307].z, fma(temp_189, fp_c3.data[0x307].x, temp_188 * fp_c3.data[0x307].y));
    temp_196 = fma(temp_191, fp_c3.data[0x30B].z, fma(temp_189, fp_c3.data[0x30B].x, temp_188 * fp_c3.data[0x30B].y));
    temp_197 = max(0.0, clamp(fma(temp_139, fp_c3.data[0x319].z, fma(temp_138, fp_c3.data[0x319].x, temp_137 * fp_c3.data[0x319].y)) + fp_c3.data[0x319].w, 0.0, 1.0) > temp_144 ? 1.0 : 0.0);
    temp_198 = fma(temp_191, fp_c3.data[0x306].z, fma(temp_189, fp_c3.data[0x306].x, temp_188 * fp_c3.data[0x306].y));
    temp_199 = temp_197 < 1.0 && 0.0 != fp_c6.data[64].z;
    temp_200 = fma(temp_191, fp_c3.data[0x304].z, fma(temp_189, fp_c3.data[0x304].x, temp_188 * fp_c3.data[0x304].y));
    temp_201 = fma(temp_191, fp_c3.data[0x305].z, fma(temp_189, fp_c3.data[0x305].x, temp_188 * fp_c3.data[0x305].y));
    temp_202 = fma(temp_191, fp_c3.data[0x309].z, fma(temp_189, fp_c3.data[0x309].x, temp_188 * fp_c3.data[0x309].y));
    temp_203 = fma(temp_191, fp_c3.data[0x30D].z, fma(temp_189, fp_c3.data[0x30D].x, temp_188 * fp_c3.data[0x30D].y));
    temp_204 = fma(temp_191, fp_c3.data[0x30E].z, fma(temp_189, fp_c3.data[0x30E].x, temp_188 * fp_c3.data[0x30E].y));
    temp_205 = fma(temp_191, fp_c3.data[0x30F].z, fma(temp_189, fp_c3.data[0x30F].x, temp_188 * fp_c3.data[0x30F].y));
    temp_206 = temp_167 * (temp_143 * temp_143) * fp_c5.data[12].x;
    temp_207 = fma(temp_52, fp_c3.data[12].x, temp_54 * fp_c3.data[12].y);
    temp_208 = fma(temp_52, fp_c3.data[13].x, temp_54 * fp_c3.data[13].y);
    temp_209 = fma(temp_58, fp_c3.data[11].z, fma(temp_52, fp_c3.data[11].x, temp_54 * fp_c3.data[11].y));
    temp_210 = fma(temp_58, fp_c3.data[12].z, temp_207);
    temp_211 = fma(temp_58, fp_c3.data[13].z, temp_208);
    temp_212 = temp_185;
    temp_213 = temp_208;
    temp_214 = temp_203;
    temp_215 = temp_204;
    temp_216 = floatBitsToInt(temp_202);
    temp_217 = floatBitsToInt(temp_207);
    temp_218 = floatBitsToInt(temp_205);
    temp_219 = floatBitsToInt(temp_198);
    temp_220 = floatBitsToInt(temp_200);
    temp_221 = floatBitsToInt(temp_196);
    temp_222 = floatBitsToInt(temp_195);
    temp_223 = floatBitsToInt(temp_206);
    temp_224 = temp_146;
    temp_225 = floatBitsToInt(temp_201);
    if (!temp_199)
    {
        temp_212 = 0.0;
    }
    temp_226 = temp_212;
    temp_227 = temp_226;
    if (!(!temp_199))
    {
        temp_228 = (-(temp_23)) > fp_c3.data[0x315].y;
        temp_229 = temp_195 + fp_c3.data[0x307].w;
        temp_230 = temp_196 + fp_c3.data[0x30B].w;
        temp_231 = temp_205 + fp_c3.data[0x30F].w;
        temp_232 = temp_200 + fp_c3.data[0x304].w;
        temp_233 = temp_201 + fp_c3.data[0x305].w;
        temp_234 = temp_198 + fp_c3.data[0x306].w;
        temp_235 = fma(temp_191, fp_c3.data[0x308].z, fma(temp_189, fp_c3.data[0x308].x, temp_188 * fp_c3.data[0x308].y)) + fp_c3.data[0x308].w;
        temp_236 = temp_202 + fp_c3.data[0x309].w;
        temp_237 = 2;
        temp_238 = temp_229;
        temp_239 = temp_232;
        temp_240 = temp_233;
        temp_241 = temp_234;
        temp_242 = floatBitsToInt(temp_231);
        temp_243 = floatBitsToInt(temp_234);
        temp_244 = floatBitsToInt(temp_232);
        temp_245 = floatBitsToInt(temp_229);
        temp_246 = floatBitsToInt(temp_233);
        temp_216 = floatBitsToInt(temp_236);
        temp_221 = floatBitsToInt(temp_230);
        if (!temp_228)
        {
            temp_237 = 1;
        }
        temp_247 = temp_237;
        temp_248 = fma(temp_191, fp_c3.data[0x30A].z, fma(temp_189, fp_c3.data[0x30A].x, temp_188 * fp_c3.data[0x30A].y)) + fp_c3.data[0x30A].w;
        temp_249 = temp_247;
        if (!((-(temp_23)) > fp_c3.data[0x315].x))
        {
            temp_249 = !temp_228 ? 0 : 1;
        }
        temp_250 = temp_249;
        temp_251 = fma(temp_191, fp_c3.data[0x30C].z, fma(temp_189, fp_c3.data[0x30C].x, temp_188 * fp_c3.data[0x30C].y)) + fp_c3.data[0x30C].w;
        temp_252 = temp_203 + fp_c3.data[0x30D].w;
        temp_253 = temp_204 + fp_c3.data[0x30E].w;
        temp_254 = temp_250 + 1;
        temp_255 = intBitsToFloat(temp_250);
        temp_217 = floatBitsToInt(temp_253);
        if (!((-(temp_23)) > fp_c3.data[0x315].z))
        {
            temp_254 = temp_250;
        }
        temp_256 = temp_254;
        temp_257 = min(temp_256, 2) << 4;
        temp_258 = temp_257 == 0;
        temp_259 = temp_257 == 16;
        temp_260 = temp_257 == 32;
        temp_261 = intBitsToFloat(temp_256);
        temp_262 = temp_260;
        if (temp_258)
        {
            temp_213 = temp_229;
        }
        temp_263 = temp_213;
        temp_264 = temp_263;
        if (temp_259)
        {
            temp_264 = temp_230;
        }
        temp_265 = temp_264;
        temp_266 = temp_265;
        if (temp_260)
        {
            temp_266 = temp_231;
        }
        temp_267 = temp_266;
        temp_268 = floatBitsToInt(temp_267);
        if (temp_258)
        {
            temp_255 = temp_232;
        }
        temp_269 = temp_255;
        temp_270 = 1.0 / temp_267;
        temp_271 = temp_269;
        if (temp_258)
        {
            temp_214 = temp_233;
            temp_215 = temp_234;
        }
        temp_272 = temp_214;
        temp_273 = temp_215;
        temp_274 = temp_272;
        temp_275 = temp_273;
        if (temp_259)
        {
            temp_271 = temp_235;
            temp_274 = temp_236;
            temp_275 = temp_248;
        }
        temp_276 = temp_271;
        temp_277 = temp_274;
        temp_278 = temp_275;
        temp_279 = temp_276;
        temp_280 = temp_277;
        temp_281 = temp_278;
        if (temp_260)
        {
            temp_279 = temp_251;
            temp_280 = temp_252;
            temp_281 = temp_253;
        }
        temp_282 = temp_279;
        temp_283 = temp_280;
        temp_284 = temp_281;
        temp_285 = temp_270 * temp_282;
        temp_286 = texture(fp_t_tcb_20, vec4(temp_285, temp_270 * temp_283, float(int(clamp(uint(max(roundEven(float(temp_256)), 0.0)), 0u, 0xFFFFu))), clamp(temp_270 * temp_284, 0.0, 1.0)));
        temp_287 = temp_256 != 0;
        temp_288 = temp_270;
        temp_289 = temp_285;
        temp_290 = temp_285;
        if (!temp_287)
        {
            temp_268 = -1;
            temp_288 = 0.0;
        }
        temp_291 = temp_268;
        temp_292 = temp_288;
        temp_293 = temp_291;
        temp_294 = temp_292;
        if (!(!temp_287))
        {
            temp_295 = temp_256 + -1;
            temp_296 = temp_295 << 2;
            temp_297 = temp_296 == 0;
            temp_298 = temp_296 == 4;
            temp_299 = temp_296 == 8;
            temp_300 = temp_296 == 12;
            temp_301 = intBitsToFloat(temp_296);
            temp_261 = intBitsToFloat(temp_295);
            temp_262 = temp_299;
            if (temp_297)
            {
                temp_289 = fp_c6.data[65].x;
            }
            temp_302 = temp_289;
            temp_303 = temp_302;
            if (temp_298)
            {
                temp_303 = fp_c6.data[65].y;
            }
            temp_304 = temp_303;
            temp_305 = temp_304;
            if (temp_299)
            {
                temp_305 = fp_c6.data[65].z;
            }
            temp_306 = temp_305;
            temp_307 = temp_306;
            if (temp_300)
            {
                temp_307 = fp_c6.data[65].w;
            }
            temp_308 = temp_307;
            temp_290 = temp_308;
            if (temp_297)
            {
                temp_301 = fp_c3.data[0x315].x;
            }
            temp_309 = temp_301;
            temp_310 = temp_309;
            if (temp_298)
            {
                temp_310 = fp_c3.data[0x315].y;
            }
            temp_311 = temp_310;
            temp_312 = temp_311;
            if (temp_299)
            {
                temp_312 = fp_c3.data[0x315].z;
            }
            temp_313 = temp_312;
            temp_314 = temp_313;
            if (temp_300)
            {
                temp_314 = fp_c3.data[0x315].w;
            }
            temp_315 = temp_314;
            temp_316 = (-(temp_23)) + (-(temp_315));
            temp_293 = !(!(temp_316 < temp_308)) ? temp_295 : -1;
            temp_294 = clamp(temp_316 * (1.0 / temp_308), 0.0, 1.0);
        }
        temp_317 = temp_293;
        temp_318 = temp_294;
        temp_319 = temp_261;
        temp_320 = temp_262;
        temp_321 = temp_290;
        temp_322 = temp_317 != -1;
        temp_323 = clamp(fma((-(temp_23)), fp_c6.data[66].x, (-(fp_c6.data[66].y))), 0.0, 1.0);
        temp_324 = temp_319;
        temp_325 = temp_320;
        temp_326 = temp_321;
        temp_223 = floatBitsToInt(temp_323);
        if (!temp_322)
        {
            temp_324 = temp_286;
        }
        temp_327 = temp_324;
        temp_328 = temp_327;
        if (!(!temp_322))
        {
            temp_329 = min(temp_317, 2) << 4;
            temp_330 = temp_329 == 16;
            temp_331 = temp_329 == 32;
            temp_325 = temp_331;
            if (temp_330)
            {
                temp_238 = temp_230;
            }
            temp_332 = temp_238;
            temp_333 = temp_332;
            if (temp_331)
            {
                temp_333 = temp_231;
            }
            temp_334 = temp_333;
            temp_245 = floatBitsToInt(temp_334);
            if (temp_330)
            {
                temp_239 = temp_235;
            }
            temp_335 = temp_239;
            temp_336 = temp_335;
            if (temp_331)
            {
                temp_336 = temp_251;
            }
            temp_337 = temp_336;
            temp_338 = 1.0 / temp_334;
            temp_244 = floatBitsToInt(temp_337);
            if (temp_330)
            {
                temp_240 = temp_236;
                temp_241 = temp_248;
            }
            temp_339 = temp_240;
            temp_340 = temp_241;
            temp_341 = temp_339;
            temp_342 = temp_340;
            if (temp_331)
            {
                temp_341 = temp_252;
                temp_342 = temp_253;
            }
            temp_343 = temp_341;
            temp_344 = temp_342;
            temp_345 = texture(fp_t_tcb_20, vec4(temp_338 * temp_337, temp_338 * temp_343, float(int(clamp(uint(max(roundEven(float(temp_317)), 0.0)), 0u, 0xFFFFu))), clamp(temp_338 * temp_344, 0.0, 1.0)));
            temp_328 = fma((-(temp_286)) + temp_345, temp_318, temp_286);
            temp_242 = floatBitsToInt(temp_338);
            temp_243 = floatBitsToInt(temp_344);
            temp_326 = temp_345;
            temp_246 = floatBitsToInt(temp_343);
        }
        temp_346 = temp_328;
        temp_347 = temp_242;
        temp_348 = temp_243;
        temp_349 = temp_244;
        temp_350 = temp_245;
        temp_351 = temp_325;
        temp_352 = temp_326;
        temp_353 = temp_246;
        temp_227 = max(0.0, (-(fma(temp_323, (-(temp_346)) + 1.0, temp_346))) + 1.0);
        temp_218 = temp_347;
        temp_219 = temp_348;
        temp_220 = temp_349;
        temp_222 = temp_350;
        temp_85 = temp_351;
        temp_224 = temp_352;
        temp_225 = temp_353;
    }
    temp_354 = temp_227;
    temp_355 = temp_216;
    temp_356 = temp_217;
    temp_357 = temp_218;
    temp_358 = temp_219;
    temp_359 = temp_220;
    temp_360 = temp_221;
    temp_361 = temp_222;
    temp_362 = temp_85;
    temp_363 = temp_223;
    temp_364 = temp_224;
    temp_365 = temp_225;
    temp_366 = 0.0 != fp_c6.data[64].w;
    temp_367 = temp_364;
    temp_368 = temp_355;
    temp_369 = temp_356;
    temp_370 = temp_357;
    temp_371 = temp_358;
    temp_372 = temp_359;
    temp_373 = temp_360;
    temp_374 = temp_361;
    temp_375 = temp_362;
    temp_376 = temp_363;
    temp_377 = temp_365;
    temp_378 = temp_354;
    temp_379 = temp_358;
    temp_380 = temp_359;
    temp_381 = temp_360;
    temp_382 = temp_361;
    temp_383 = temp_365;
    temp_384 = temp_354;
    temp_385 = temp_358;
    temp_386 = temp_359;
    temp_387 = temp_360;
    temp_388 = temp_361;
    temp_389 = temp_365;
    if (!temp_366)
    {
        temp_367 = 1.0;
    }
    temp_390 = temp_367;
    temp_391 = temp_390;
    if (!(!temp_366))
    {
        temp_392 = (min(max(0, int(trunc(log2(max(temp_23 * fp_c3.data[151].x, 1.0)) * 0.693147182 * fp_c3.data[150].w))), -2 + floatBitsToInt(fp_c3.data[149].z) + 1) * floatBitsToInt(fp_c3.data[148].y) + min(max(0, int(trunc(temp_12 * float(floatBitsToInt(fp_c3.data[148].x))))), -2 + floatBitsToInt(fp_c3.data[148].x) + 1) * floatBitsToInt(fp_c3.data[149].y) + min(max(0, int(trunc(temp_11 * float(floatBitsToInt(fp_c3.data[149].y))))), -2 + floatBitsToInt(fp_c3.data[149].y) + 1)) * floatBitsToInt(fp_c3.data[148].w) + floatBitsToInt(fp_c3.data[148].z) << 2;
        temp_392 = floatBitsToInt(readInvocationARB(intBitsToFloat(temp_392), gl_SubGroupInvocationARB & 0xFFFFFFFCu));
        temp_393 = uintBitsToFloat(fp_s0.data[int(uint(temp_392 + 8) >> 2)]);
        temp_394 = floatBitsToInt(temp_393) > 0;
        temp_395 = intBitsToFloat(temp_392);
        if (!temp_394)
        {
            temp_395 = 1.0;
        }
        temp_396 = temp_395;
        temp_397 = temp_396;
        if (!(!temp_394))
        {
            temp_398 = 0;
            temp_399 = undef;
            temp_400 = undef;
            temp_401 = undef;
            temp_402 = undef;
            temp_403 = 0.0;
            temp_404 = undef;
            temp_405 = undef;
            temp_406 = 0.0;
            temp_407 = temp_354;
            temp_408 = 1.0;
            do
            {
                temp_409 = temp_398;
                temp_410 = temp_368;
                temp_411 = temp_369;
                temp_412 = temp_370;
                temp_413 = temp_371;
                temp_414 = temp_372;
                temp_415 = temp_373;
                temp_416 = temp_374;
                temp_417 = temp_375;
                temp_418 = temp_376;
                temp_419 = temp_399;
                temp_420 = temp_400;
                temp_421 = temp_401;
                temp_422 = temp_402;
                temp_423 = temp_403;
                temp_424 = temp_404;
                temp_425 = temp_405;
                temp_426 = temp_406;
                temp_427 = floatBitsToInt(temp_407);
                temp_428 = temp_408;
                temp_429 = temp_377;
                temp_430 = uintBitsToFloat(fp_s0.data[int(uint(int(fp_s0.data[int(uint(temp_392 + 12) >> 2)]) + floatBitsToInt(fp_c3.data[149].x) + temp_409 << 2) >> 2)]);
                temp_431 = floatBitsToInt(temp_430) * 96;
                temp_432 = temp_431 + 96;
                temp_433 = uintBitsToFloat(fp_s1.data[int(uint(temp_432) >> 2)]);
                temp_434 = uintBitsToFloat(fp_s1.data[int(uint(temp_432 + 8) >> 2)]);
                temp_435 = uintBitsToFloat(fp_s1.data[int(uint(temp_432 + 12) >> 2)]);
                temp_436 = temp_409 + 1;
                temp_437 = temp_431 + 80;
                temp_398 = temp_436;
                temp_438 = temp_417;
                temp_439 = temp_420;
                temp_440 = temp_421;
                temp_441 = temp_422;
                temp_442 = temp_423;
                temp_443 = temp_424;
                temp_444 = temp_425;
                temp_445 = temp_418;
                temp_446 = temp_419;
                temp_447 = temp_420;
                temp_448 = temp_421;
                temp_449 = temp_422;
                temp_450 = temp_423;
                temp_451 = temp_424;
                temp_452 = temp_425;
                temp_453 = temp_426;
                temp_454 = intBitsToFloat(temp_427);
                temp_455 = temp_428;
                temp_456 = temp_410;
                temp_457 = temp_411;
                temp_458 = temp_412;
                temp_459 = temp_413;
                temp_460 = temp_414;
                temp_461 = temp_415;
                temp_462 = temp_416;
                temp_463 = temp_417;
                temp_464 = temp_418;
                temp_465 = temp_419;
                temp_466 = temp_420;
                temp_467 = temp_421;
                temp_468 = temp_422;
                temp_469 = temp_423;
                temp_470 = temp_424;
                temp_471 = temp_425;
                temp_472 = temp_426;
                temp_473 = temp_427;
                temp_474 = temp_428;
                temp_475 = temp_429;
                if (!(int(fp_s1.data[int(uint(temp_431 + 16) >> 2)]) != 202 || !((floatBitsToInt(temp_433) | int(fp_s1.data[int(uint(temp_432 + 4) >> 2)])) != 0)))
                {
                    temp_476 = floatBitsToInt(temp_430) * 96 + 32;
                    temp_477 = temp_476 + 32;
                    temp_478 = uintBitsToFloat(fp_s1.data[int(uint(temp_477 + 12) >> 2)]);
                    temp_479 = temp_476 + 16;
                    temp_480 = uintBitsToFloat(fp_s1.data[int(uint(temp_476 + 4) >> 2)]);
                    temp_481 = uintBitsToFloat(fp_s1.data[int(uint(temp_476 + 8) >> 2)]);
                    temp_482 = uintBitsToFloat(fp_s1.data[int(uint(temp_476 + 12) >> 2)]);
                    temp_483 = uintBitsToFloat(fp_s1.data[int(uint(temp_479) >> 2)]);
                    temp_484 = temp_478 + fma(temp_194, uintBitsToFloat(fp_s1.data[int(uint(temp_477 + 8) >> 2)]), fma(temp_192, uintBitsToFloat(fp_s1.data[int(uint(temp_477) >> 2)]), temp_193 * uintBitsToFloat(fp_s1.data[int(uint(temp_477 + 4) >> 2)])));
                    temp_485 = fma(temp_192, temp_483, temp_193 * uintBitsToFloat(fp_s1.data[int(uint(temp_479 + 4) >> 2)]));
                    temp_486 = uintBitsToFloat(fp_s1.data[int(uint(temp_479 + 12) >> 2)]) + fma(temp_194, uintBitsToFloat(fp_s1.data[int(uint(temp_479 + 8) >> 2)]), temp_485);
                    temp_487 = temp_482 + fma(temp_194, temp_481, fma(temp_192, uintBitsToFloat(fp_s1.data[int(uint(temp_476) >> 2)]), temp_193 * temp_480));
                    temp_488 = floatBitsToInt(temp_480);
                    temp_489 = floatBitsToInt(temp_481);
                    temp_490 = floatBitsToInt(temp_482);
                    temp_491 = floatBitsToInt(temp_485);
                    temp_492 = floatBitsToInt(temp_487);
                    temp_493 = floatBitsToInt(temp_486);
                    temp_494 = floatBitsToInt(temp_487);
                    temp_495 = floatBitsToInt(temp_486);
                    temp_496 = floatBitsToInt(temp_483);
                    temp_456 = floatBitsToInt(temp_478);
                    temp_457 = floatBitsToInt(temp_480);
                    temp_458 = floatBitsToInt(temp_481);
                    temp_459 = floatBitsToInt(temp_482);
                    temp_460 = floatBitsToInt(temp_485);
                    temp_461 = floatBitsToInt(temp_487);
                    temp_462 = floatBitsToInt(temp_486);
                    temp_475 = floatBitsToInt(temp_483);
                    if (!(temp_484 >= 1.0))
                    {
                        temp_497 = uintBitsToFloat(fp_s1.data[int(uint(temp_437) >> 2)]);
                        temp_498 = uintBitsToFloat(fp_s1.data[int(uint(temp_437 + 4) >> 2)]);
                        temp_499 = uintBitsToFloat(fp_s1.data[int(uint(temp_437 + 8) >> 2)]);
                        temp_500 = uintBitsToFloat(fp_s1.data[int(uint(temp_437 + 12) >> 2)]);
                        temp_501 = float(bitfieldExtract(floatBitsToUint(temp_497) >> 2, 0, 2));
                        temp_502 = temp_501 != 1.0;
                        temp_503 = temp_502;
                        temp_504 = floatBitsToInt(temp_500);
                        if (!temp_502)
                        {
                            temp_438 = false;
                        }
                        temp_505 = temp_438;
                        temp_506 = temp_505;
                        if (!(!temp_502))
                        {
                            temp_507 = fma(abs(fma(temp_11, 2.0, -1.0) * fp_c3.data[15].z) * 0.714285731 * (abs(fma(temp_11, 2.0, -1.0) * fp_c3.data[15].z) * 0.714285731), -0.899999976, 0.899999976);
                            temp_508 = (temp_501 + -1.0) * ((-(abs(fma(temp_12, 2.0, -1.0) * fp_c6.data[40].y))) + temp_507);
                            temp_488 = floatBitsToInt(temp_508);
                            temp_489 = floatBitsToInt(temp_507);
                            temp_490 = 0x3F800000;
                            temp_491 = 0x3F666666;
                            temp_506 = temp_508 < 0.0;
                        }
                        temp_509 = temp_488;
                        temp_510 = temp_489;
                        temp_511 = temp_490;
                        temp_512 = temp_491;
                        temp_513 = temp_506;
                        temp_514 = temp_509;
                        temp_515 = temp_510;
                        temp_516 = temp_511;
                        temp_517 = temp_512;
                        temp_518 = temp_513;
                        if (temp_513)
                        {
                            temp_503 = false;
                        }
                        temp_519 = temp_503;
                        temp_520 = bitfieldExtract(floatBitsToUint(temp_434), 0, 4);
                        temp_521 = float(bitfieldExtract(floatBitsToUint(temp_434) >> 4, 0, 12));
                        temp_522 = bitfieldExtract(floatBitsToUint(temp_497), 0, 2);
                        temp_523 = float(bitfieldExtract(floatBitsToUint(temp_497) >> 4, 0, 12));
                        temp_524 = temp_519;
                        temp_525 = temp_519;
                        if (!temp_513)
                        {
                            temp_526 = float(bitfieldExtract(floatBitsToUint(temp_499), 8, 8));
                            temp_527 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_500)).y;
                            temp_528 = int(temp_520) != 2;
                            temp_529 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_498)).x;
                            temp_530 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_500)).x + fp_c3.data[12].w;
                            temp_531 = (-(temp_529)) + (-0.0 + unpackHalf2x16(floatBitsToUint(temp_498)).y);
                            temp_532 = temp_527 + temp_530;
                            temp_533 = float(bitfieldExtract(floatBitsToUint(temp_499), 16, 8));
                            temp_534 = 1.0 / ((-(temp_532)) + ((-(temp_527)) + temp_530));
                            temp_535 = ((-(temp_533)) + float(bitfieldExtract(floatBitsToUint(temp_499), 24, 8))) * 0.00392156886;
                            temp_536 = clamp((temp_33 + (-(temp_532))) * temp_534, 0.0, 1.0);
                            temp_537 = 1.0 / temp_531;
                            temp_538 = clamp(fma(temp_526, -0.00392156886, (-(temp_484)) + 1.0) * (1.0 / (((-(temp_526)) + float(bitfieldExtract(floatBitsToUint(temp_499), 0, 8))) * 0.00392156886)), 0.0, 1.0) * 0.00392156886;
                            temp_539 = 1.0 / temp_535;
                            temp_540 = (-(clamp((sqrt(temp_24) + (-(temp_529))) * temp_537, 0.0, 1.0))) + 1.0;
                            temp_541 = (-(clamp(fma(temp_533, -0.00392156886, (-(temp_536)) + 1.0) * temp_539, 0.0, 1.0))) + 1.0;
                            temp_542 = clamp(temp_541 * (temp_540 * (float(bitfieldExtract(floatBitsToUint(temp_497), 24, 8)) * temp_538)), 0.0, 1.0);
                            temp_543 = clamp(temp_540 * (float(bitfieldExtract(floatBitsToUint(temp_497), 16, 8)) * temp_538), 0.0, 1.0);
                            temp_544 = temp_542;
                            temp_545 = temp_539;
                            temp_546 = floatBitsToInt(temp_540);
                            temp_547 = floatBitsToInt(temp_541);
                            temp_548 = floatBitsToInt(temp_537);
                            temp_549 = floatBitsToInt(temp_534);
                            temp_550 = floatBitsToInt(temp_531);
                            temp_551 = floatBitsToInt(temp_535);
                            temp_552 = floatBitsToInt(temp_536);
                            temp_553 = temp_528;
                            temp_554 = temp_528;
                            temp_504 = floatBitsToInt(temp_540);
                            temp_514 = floatBitsToInt(temp_541);
                            temp_515 = floatBitsToInt(temp_537);
                            temp_516 = floatBitsToInt(temp_534);
                            temp_517 = floatBitsToInt(temp_531);
                            temp_518 = temp_528;
                            temp_445 = floatBitsToInt(temp_535);
                            temp_446 = floatBitsToInt(temp_543);
                            temp_496 = floatBitsToInt(temp_536);
                            if (!temp_528)
                            {
                                temp_544 = temp_542 * ((-(clamp(sqrt(fma(temp_16 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_435)).y + fp_c3.data[13].w)), temp_16 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_435)).y + fp_c3.data[13].w)), fma(temp_14 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_434)).y + fp_c3.data[11].w)), temp_14 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_434)).y + fp_c3.data[11].w)), (temp_33 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_435)).x + fp_c3.data[12].w))) * (temp_33 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_435)).x + fp_c3.data[12].w)))))) * 3.33333325, 0.0, 1.0))) + 1.0);
                            }
                            temp_555 = temp_544;
                            temp_556 = temp_543 != (-(temp_555));
                            if (!temp_556)
                            {
                                temp_524 = false;
                            }
                            temp_557 = temp_524;
                            temp_525 = temp_557;
                            if (!(!temp_556))
                            {
                                temp_558 = int(temp_522) != 0;
                                if (!temp_558)
                                {
                                    temp_559 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_487, temp_486, temp_484), 0.0);
                                    temp_560 = temp_559;
                                }
                                else
                                {
                                    temp_561 = uint(int(min(uint(int(temp_522) + -1), 3u)) << 2) >> 2;
                                    temp_562 = fp_c1.data[int(temp_561 >> 2)][int(temp_561) & 3];
                                    if (!(floatBitsToInt(temp_562) == 0x33F0))
                                    {
                                        temp_563 = floatBitsToInt(temp_562) == 0x3570;
                                        if (!temp_563)
                                        {
                                            temp_564 = true;
                                        }
                                    }
                                    if (!temp_563)
                                    {
                                        if (!temp_564)
                                        {
                                            temp_565 = fma(temp_523, 3.05250323E-05, temp_486);
                                            temp_566 = fma(temp_523, 3.05250323E-05, temp_487);
                                            temp_567 = fma(temp_523, -3.05250323E-05, temp_487);
                                            temp_568 = fma(temp_523, -3.05250323E-05, temp_486);
                                            temp_569 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_566, temp_565, temp_484), 0.0);
                                            temp_570 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_567, temp_565, temp_484), 0.0);
                                            temp_571 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_566, temp_568, temp_484), 0.0);
                                            temp_572 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_567, temp_568, temp_484), 0.0);
                                            temp_546 = floatBitsToInt(temp_571);
                                            temp_547 = floatBitsToInt(temp_572);
                                            temp_548 = floatBitsToInt(temp_433);
                                            temp_549 = floatBitsToInt(temp_484);
                                            temp_550 = floatBitsToInt(temp_484);
                                            temp_442 = temp_433;
                                            temp_560 = (temp_569 + temp_570 + temp_571 + temp_572) * 0.25;
                                            temp_552 = floatBitsToInt(temp_433);
                                        }
                                    }
                                    if (false || temp_564 || temp_563)
                                    {
                                        if (!temp_564 || temp_563)
                                        {
                                            temp_563 = false;
                                            temp_573 = fma(temp_523, 6.10500647E-05, temp_486);
                                            temp_574 = fma(temp_523, 6.10500647E-05, temp_487);
                                            temp_575 = fma(temp_523, -6.10500647E-05, temp_487);
                                            temp_576 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_574, temp_573, temp_484), 0.0);
                                            temp_577 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_487, temp_573, temp_484), 0.0);
                                            temp_578 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_575, temp_573, temp_484), 0.0);
                                            temp_579 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_574, temp_486, temp_484), 0.0);
                                            temp_580 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_487, temp_486, temp_484), 0.0);
                                            temp_581 = fma(temp_523, -6.10500647E-05, temp_486);
                                            temp_582 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_575, temp_486, temp_484), 0.0);
                                            temp_583 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_574, temp_581, temp_484), 0.0);
                                            temp_584 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_487, temp_581, temp_484), 0.0);
                                            temp_585 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_575, temp_581, temp_484), 0.0);
                                            temp_586 = temp_576 + temp_577 + temp_578 + temp_579;
                                            temp_546 = floatBitsToInt(temp_584);
                                            temp_547 = floatBitsToInt(temp_484);
                                            temp_548 = floatBitsToInt(temp_433);
                                            temp_549 = floatBitsToInt(temp_484);
                                            temp_550 = floatBitsToInt(temp_585);
                                            temp_551 = floatBitsToInt(temp_484);
                                            temp_439 = floatBitsToInt(temp_577);
                                            temp_440 = floatBitsToInt(temp_586);
                                            temp_441 = floatBitsToInt(temp_579);
                                            temp_442 = temp_433;
                                            temp_560 = (temp_580 + temp_586 + temp_582 + temp_583 + temp_584 + temp_585) * 0.111111112;
                                            temp_552 = floatBitsToInt(temp_575);
                                        }
                                        if (false || temp_564)
                                        {
                                            temp_564 = false;
                                            temp_587 = int(temp_522) != 3;
                                            if (temp_587)
                                            {
                                                temp_545 = 0.0;
                                            }
                                            temp_588 = temp_545;
                                            temp_560 = temp_588;
                                            if (!temp_587)
                                            {
                                                temp_589 = fma(temp_523, 9.15751007E-05, temp_486);
                                                temp_590 = fma(temp_523, 9.15751007E-05, temp_487);
                                                temp_591 = fma(temp_523, 3.05250323E-05, temp_487);
                                                temp_592 = fma(temp_523, -3.05250323E-05, temp_487);
                                                temp_593 = fma(temp_523, -9.15751007E-05, temp_487);
                                                temp_594 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_590, temp_589, temp_484), 0.0);
                                                temp_595 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_591, temp_589, temp_484), 0.0);
                                                temp_596 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_592, temp_589, temp_484), 0.0);
                                                temp_597 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_593, temp_589, temp_484), 0.0);
                                                temp_598 = fma(temp_523, 3.05250323E-05, temp_486);
                                                temp_599 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_590, temp_598, temp_484), 0.0);
                                                temp_600 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_591, temp_598, temp_484), 0.0);
                                                temp_601 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_592, temp_598, temp_484), 0.0);
                                                temp_602 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_593, temp_598, temp_484), 0.0);
                                                temp_603 = fma(temp_523, -3.05250323E-05, temp_486);
                                                temp_604 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_590, temp_603, temp_484), 0.0);
                                                temp_605 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_591, temp_603, temp_484), 0.0);
                                                temp_606 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_592, temp_603, temp_484), 0.0);
                                                temp_607 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_593, temp_603, temp_484), 0.0);
                                                temp_608 = temp_601 + (temp_600 + (temp_594 + temp_595 + temp_596 + temp_597 + temp_599)) + temp_602 + temp_604;
                                                temp_609 = fma(temp_523, -9.15751007E-05, temp_486);
                                                temp_610 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_590, temp_609, temp_484), 0.0);
                                                temp_611 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_591, temp_609, temp_484), 0.0);
                                                temp_612 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_592, temp_609, temp_484), 0.0);
                                                temp_613 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_593, temp_609, temp_484), 0.0);
                                                temp_614 = temp_606 + (temp_605 + temp_608) + temp_607 + temp_610 + temp_611 + temp_612 + temp_613;
                                                temp_546 = floatBitsToInt(temp_607);
                                                temp_547 = floatBitsToInt(temp_611);
                                                temp_548 = floatBitsToInt(temp_590);
                                                temp_549 = floatBitsToInt(temp_610);
                                                temp_550 = floatBitsToInt(temp_484);
                                                temp_551 = floatBitsToInt(temp_484);
                                                temp_439 = floatBitsToInt(temp_614);
                                                temp_440 = floatBitsToInt(temp_606);
                                                temp_441 = floatBitsToInt(temp_608);
                                                temp_442 = temp_433;
                                                temp_560 = temp_614 * 0.0625;
                                                temp_552 = floatBitsToInt(temp_433);
                                            }
                                        }
                                    }
                                }
                                temp_615 = temp_546;
                                temp_616 = temp_547;
                                temp_617 = temp_548;
                                temp_618 = temp_549;
                                temp_619 = temp_550;
                                temp_620 = temp_551;
                                temp_621 = temp_439;
                                temp_622 = temp_440;
                                temp_623 = temp_441;
                                temp_624 = temp_442;
                                temp_625 = temp_560;
                                temp_626 = temp_552;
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
                                if (!(!(int(temp_520) >= 2)))
                                {
                                    temp_638 = temp_528;
                                    if (!temp_638)
                                    {
                                        temp_639 = fma(temp_521, 6.10500647E-05, temp_486);
                                        temp_640 = fma(temp_521, 6.10500647E-05, temp_487);
                                        temp_641 = fma(temp_521, -6.10500647E-05, temp_487);
                                        temp_642 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_640, temp_639, temp_484), 0.0);
                                        temp_643 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_487, temp_639, temp_484), 0.0);
                                        temp_644 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_641, temp_639, temp_484), 0.0);
                                        temp_645 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_640, temp_486, temp_484), 0.0);
                                        temp_646 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_487, temp_486, temp_484), 0.0);
                                        temp_647 = fma(temp_521, -6.10500647E-05, temp_486);
                                        temp_648 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_641, temp_486, temp_484), 0.0);
                                        temp_649 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_640, temp_647, temp_484), 0.0);
                                        temp_650 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_487, temp_647, temp_484), 0.0);
                                        temp_651 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_641, temp_647, temp_484), 0.0);
                                        temp_628 = floatBitsToInt(temp_651);
                                        temp_629 = floatBitsToInt(temp_484);
                                        temp_630 = floatBitsToInt(temp_433);
                                        temp_631 = floatBitsToInt(temp_650);
                                        temp_632 = floatBitsToInt(temp_647);
                                        temp_493 = floatBitsToInt(temp_647);
                                        temp_633 = floatBitsToInt(temp_484);
                                        temp_652 = (temp_646 + (temp_642 + temp_643 + temp_644 + temp_645) + temp_648 + temp_649 + temp_650 + temp_651) * 0.111111112;
                                        temp_637 = floatBitsToInt(temp_641);
                                        temp_653 = true;
                                    }
                                }
                                if (!temp_653 || temp_638)
                                {
                                    if (!temp_638)
                                    {
                                        temp_654 = int(temp_520) != 1;
                                        temp_553 = temp_654;
                                        temp_554 = temp_654;
                                    }
                                    if (!temp_654 && !temp_638)
                                    {
                                        if (!temp_558)
                                        {
                                            temp_655 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_487, temp_486, temp_484), 0.0);
                                            temp_652 = temp_655;
                                            temp_653 = true;
                                        }
                                        else
                                        {
                                            temp_656 = uint((int(min(uint(int(temp_522) + -1), 3u)) << 2) + 16) >> 2;
                                            temp_657 = fp_c1.data[int(temp_656 >> 2)][int(temp_656) & 3];
                                            if (!(floatBitsToInt(temp_657) == 0x4100))
                                            {
                                                temp_658 = floatBitsToInt(temp_657) == 0x4280;
                                                if (!temp_658)
                                                {
                                                    temp_659 = true;
                                                }
                                            }
                                            if (!temp_658)
                                            {
                                                if (!temp_659)
                                                {
                                                    temp_660 = fma(temp_521, 3.05250323E-05, temp_486);
                                                    temp_661 = fma(temp_521, 3.05250323E-05, temp_487);
                                                    temp_662 = fma(temp_521, -3.05250323E-05, temp_486);
                                                    temp_663 = fma(temp_521, -3.05250323E-05, temp_487);
                                                    temp_664 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_661, temp_660, temp_484), 0.0);
                                                    temp_665 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_663, temp_660, temp_484), 0.0);
                                                    temp_666 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_661, temp_662, temp_484), 0.0);
                                                    temp_667 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_663, temp_662, temp_484), 0.0);
                                                    temp_628 = floatBitsToInt(temp_665);
                                                    temp_629 = floatBitsToInt(temp_666);
                                                    temp_630 = floatBitsToInt(temp_433);
                                                    temp_631 = floatBitsToInt(temp_667);
                                                    temp_632 = floatBitsToInt(temp_662);
                                                    temp_492 = floatBitsToInt(temp_663);
                                                    temp_493 = floatBitsToInt(temp_660);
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
                                                    temp_668 = fma(temp_521, 6.10500647E-05, temp_486);
                                                    temp_669 = fma(temp_521, 6.10500647E-05, temp_487);
                                                    temp_670 = fma(temp_521, -6.10500647E-05, temp_487);
                                                    temp_671 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_669, temp_668, temp_484), 0.0);
                                                    temp_672 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_487, temp_668, temp_484), 0.0);
                                                    temp_673 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_670, temp_668, temp_484), 0.0);
                                                    temp_674 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_669, temp_486, temp_484), 0.0);
                                                    temp_675 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_487, temp_486, temp_484), 0.0);
                                                    temp_676 = fma(temp_521, -6.10500647E-05, temp_486);
                                                    temp_677 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_670, temp_486, temp_484), 0.0);
                                                    temp_678 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_669, temp_676, temp_484), 0.0);
                                                    temp_679 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_487, temp_676, temp_484), 0.0);
                                                    temp_680 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_670, temp_676, temp_484), 0.0);
                                                    temp_628 = floatBitsToInt(temp_680);
                                                    temp_629 = floatBitsToInt(temp_484);
                                                    temp_630 = floatBitsToInt(temp_433);
                                                    temp_631 = floatBitsToInt(temp_679);
                                                    temp_632 = floatBitsToInt(temp_676);
                                                    temp_493 = floatBitsToInt(temp_676);
                                                    temp_633 = floatBitsToInt(temp_484);
                                                    temp_652 = (temp_675 + (temp_671 + temp_672 + temp_673 + temp_674) + temp_677 + temp_678 + temp_679 + temp_680) * 0.111111112;
                                                    temp_637 = floatBitsToInt(temp_670);
                                                    temp_653 = true;
                                                }
                                                if (!temp_653 || temp_659)
                                                {
                                                    temp_659 = false;
                                                    temp_681 = int(temp_522) != 3;
                                                    if (temp_681)
                                                    {
                                                        temp_627 = 0.0;
                                                    }
                                                    temp_682 = temp_627;
                                                    temp_652 = temp_682;
                                                    temp_653 = temp_681;
                                                    if (!temp_653)
                                                    {
                                                        temp_683 = fma(temp_521, 9.15751007E-05, temp_486);
                                                        temp_684 = fma(temp_521, 9.15751007E-05, temp_487);
                                                        temp_685 = fma(temp_521, 3.05250323E-05, temp_487);
                                                        temp_686 = fma(temp_521, -3.05250323E-05, temp_487);
                                                        temp_687 = fma(temp_521, -9.15751007E-05, temp_487);
                                                        temp_688 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_684, temp_683, temp_484), 0.0);
                                                        temp_689 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_685, temp_683, temp_484), 0.0);
                                                        temp_690 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_686, temp_683, temp_484), 0.0);
                                                        temp_691 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_687, temp_683, temp_484), 0.0);
                                                        temp_692 = fma(temp_521, 3.05250323E-05, temp_486);
                                                        temp_693 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_684, temp_692, temp_484), 0.0);
                                                        temp_694 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_685, temp_692, temp_484), 0.0);
                                                        temp_695 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_686, temp_692, temp_484), 0.0);
                                                        temp_696 = temp_688 + temp_689 + temp_690;
                                                        temp_697 = fma(temp_521, -3.05250323E-05, temp_486);
                                                        temp_698 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_687, temp_692, temp_484), 0.0);
                                                        temp_699 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_685, temp_697, temp_484), 0.0);
                                                        temp_700 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_684, temp_697, temp_484), 0.0);
                                                        temp_701 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_686, temp_697, temp_484), 0.0);
                                                        temp_702 = fma(temp_521, -9.15751007E-05, temp_486);
                                                        temp_703 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_687, temp_697, temp_484), 0.0);
                                                        temp_704 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_684, temp_702, temp_484), 0.0);
                                                        temp_705 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_685, temp_702, temp_484), 0.0);
                                                        temp_706 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_686, temp_702, temp_484), 0.0);
                                                        temp_707 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_433) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_433) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_687, temp_702, temp_484), 0.0);
                                                        temp_708 = temp_699 + (temp_695 + (temp_694 + (temp_696 + temp_691 + temp_693)) + temp_698 + temp_700);
                                                        temp_709 = temp_701 + temp_708 + temp_703;
                                                        temp_710 = temp_709 + temp_704;
                                                        temp_628 = floatBitsToInt(temp_702);
                                                        temp_629 = floatBitsToInt(temp_702);
                                                        temp_630 = floatBitsToInt(temp_710);
                                                        temp_631 = floatBitsToInt(temp_484);
                                                        temp_632 = floatBitsToInt(temp_484);
                                                        temp_492 = floatBitsToInt(temp_433);
                                                        temp_493 = floatBitsToInt(temp_484);
                                                        temp_633 = floatBitsToInt(temp_702);
                                                        temp_634 = floatBitsToInt(temp_695);
                                                        temp_635 = floatBitsToInt(temp_696);
                                                        temp_636 = floatBitsToInt(temp_698);
                                                        temp_443 = floatBitsToInt(temp_708);
                                                        temp_444 = floatBitsToInt(temp_709);
                                                        temp_652 = (temp_710 + temp_705 + temp_706 + temp_707) * 0.0625;
                                                        temp_637 = floatBitsToInt(temp_433);
                                                        temp_653 = true;
                                                    }
                                                }
                                            }
                                        }
                                    }
                                    else
                                    {
                                        temp_638 = false;
                                        temp_711 = temp_553;
                                        temp_554 = temp_711;
                                        temp_652 = temp_625;
                                    }
                                }
                                temp_653 = false;
                                temp_712 = temp_628;
                                temp_713 = temp_629;
                                temp_714 = temp_630;
                                temp_715 = temp_631;
                                temp_716 = temp_632;
                                temp_717 = temp_492;
                                temp_718 = temp_493;
                                temp_719 = temp_554;
                                temp_720 = temp_633;
                                temp_721 = temp_634;
                                temp_722 = temp_635;
                                temp_723 = temp_636;
                                temp_724 = temp_443;
                                temp_725 = temp_444;
                                temp_726 = temp_652;
                                temp_727 = temp_637;
                                temp_504 = temp_712;
                                temp_514 = temp_713;
                                temp_515 = temp_714;
                                temp_516 = temp_715;
                                temp_517 = temp_716;
                                temp_494 = temp_717;
                                temp_495 = temp_718;
                                temp_518 = temp_719;
                                temp_445 = temp_720;
                                temp_447 = temp_721;
                                temp_448 = temp_722;
                                temp_449 = temp_723;
                                temp_450 = temp_543 * ((-(temp_625)) + 1.0);
                                temp_451 = temp_724;
                                temp_452 = temp_725;
                                temp_453 = ((-(temp_726)) + 1.0) * temp_555;
                                temp_525 = true;
                                temp_496 = temp_727;
                            }
                        }
                        temp_728 = temp_504;
                        temp_729 = temp_514;
                        temp_730 = temp_515;
                        temp_731 = temp_516;
                        temp_732 = temp_517;
                        temp_733 = temp_494;
                        temp_734 = temp_495;
                        temp_735 = temp_518;
                        temp_736 = temp_445;
                        temp_737 = temp_446;
                        temp_738 = temp_447;
                        temp_739 = temp_448;
                        temp_740 = temp_449;
                        temp_741 = temp_450;
                        temp_742 = temp_451;
                        temp_743 = temp_452;
                        temp_744 = temp_453;
                        temp_745 = temp_525;
                        temp_746 = temp_496;
                        temp_456 = temp_728;
                        temp_457 = temp_729;
                        temp_458 = temp_730;
                        temp_459 = temp_731;
                        temp_460 = temp_732;
                        temp_461 = temp_733;
                        temp_462 = temp_734;
                        temp_463 = temp_735;
                        temp_464 = temp_736;
                        temp_465 = temp_737;
                        temp_466 = temp_738;
                        temp_467 = temp_739;
                        temp_468 = temp_740;
                        temp_469 = temp_741;
                        temp_470 = temp_742;
                        temp_471 = temp_743;
                        temp_472 = temp_744;
                        temp_475 = temp_746;
                        if (temp_745)
                        {
                            temp_454 = max(intBitsToFloat(temp_427), temp_741);
                            temp_455 = min((-(temp_744)) + 1.0, temp_428);
                        }
                        temp_747 = floatBitsToInt(temp_454);
                        temp_748 = temp_455;
                        temp_473 = temp_747;
                        temp_474 = temp_748;
                    }
                }
                temp_749 = temp_456;
                temp_750 = temp_457;
                temp_751 = temp_458;
                temp_752 = temp_459;
                temp_753 = temp_460;
                temp_754 = temp_461;
                temp_755 = temp_462;
                temp_756 = temp_463;
                temp_757 = temp_464;
                temp_758 = temp_465;
                temp_759 = temp_466;
                temp_760 = temp_467;
                temp_761 = temp_468;
                temp_762 = temp_469;
                temp_763 = temp_470;
                temp_764 = temp_471;
                temp_765 = temp_472;
                temp_766 = temp_473;
                temp_767 = temp_474;
                temp_768 = temp_475;
                temp_368 = temp_749;
                temp_369 = temp_750;
                temp_370 = temp_751;
                temp_371 = temp_752;
                temp_372 = temp_753;
                temp_373 = temp_754;
                temp_374 = temp_755;
                temp_375 = temp_756;
                temp_376 = temp_757;
                temp_399 = temp_758;
                temp_400 = temp_759;
                temp_401 = temp_760;
                temp_402 = temp_761;
                temp_403 = temp_762;
                temp_404 = temp_763;
                temp_405 = temp_764;
                temp_406 = temp_765;
                temp_407 = intBitsToFloat(temp_766);
                temp_408 = temp_767;
                temp_377 = temp_768;
                temp_379 = temp_752;
                temp_380 = temp_753;
                temp_381 = temp_754;
                temp_382 = temp_755;
                temp_383 = temp_768;
                if (temp_436 >= floatBitsToInt(temp_393))
                {
                    temp_769 = true;
                    if (temp_769)
                    {
                        break;
                    }
                }
            }
            while (true);
            temp_769 = false;
            temp_378 = intBitsToFloat(temp_766);
            temp_397 = temp_767;
        }
        temp_770 = temp_378;
        temp_771 = temp_397;
        temp_772 = temp_379;
        temp_773 = temp_380;
        temp_774 = temp_381;
        temp_775 = temp_382;
        temp_776 = temp_383;
        temp_384 = temp_770;
        temp_391 = temp_771;
        temp_385 = temp_772;
        temp_386 = temp_773;
        temp_387 = temp_774;
        temp_388 = temp_775;
        temp_389 = temp_776;
    }
    temp_777 = temp_384;
    temp_778 = temp_391;
    temp_779 = temp_385;
    temp_780 = temp_386;
    temp_781 = temp_387;
    temp_782 = temp_388;
    temp_783 = temp_389;
    temp_784 = 1.0 / (fma(temp_155, fp_c3.data[40].z, fma(temp_154, fp_c3.data[40].x, temp_153 * fp_c3.data[40].y)) + fp_c3.data[40].w);
    temp_785 = 1.0 / (fma(temp_155, fp_c3.data[37].z, fma(temp_154, fp_c3.data[37].x, temp_153 * fp_c3.data[37].y)) + fp_c3.data[37].w);
    temp_786 = texture(fp_t_tcb_24, vec2((fma(temp_155, fp_c3.data[38].z, fma(temp_154, fp_c3.data[38].x, temp_153 * fp_c3.data[38].y)) + fp_c3.data[38].w) * temp_784, (fma(temp_155, fp_c3.data[39].z, fma(temp_154, fp_c3.data[39].x, temp_153 * fp_c3.data[39].y)) + fp_c3.data[39].w) * temp_784)).x;
    temp_787 = texture(fp_t_tcb_22, vec2((fma(temp_155, fp_c3.data[35].z, fma(temp_154, fp_c3.data[35].x, temp_153 * fp_c3.data[35].y)) + fp_c3.data[35].w) * temp_785, (fma(temp_155, fp_c3.data[36].z, fma(temp_154, fp_c3.data[36].x, temp_153 * fp_c3.data[36].y)) + fp_c3.data[36].w) * temp_785)).x;
    temp_788 = (min(max(0, int(trunc(log2(max(temp_23 * fp_c3.data[151].x, 1.0)) * 0.693147182 * fp_c3.data[150].w))), floatBitsToInt(fp_c3.data[149].z) + -1) * floatBitsToInt(fp_c3.data[148].y) + min(max(0, int(trunc(temp_12 * float(floatBitsToInt(fp_c3.data[148].x))))), floatBitsToInt(fp_c3.data[148].x) + -1) * floatBitsToInt(fp_c3.data[149].y) + min(max(0, int(trunc(temp_11 * float(floatBitsToInt(fp_c3.data[149].y))))), floatBitsToInt(fp_c3.data[149].y) + -1)) * floatBitsToInt(fp_c3.data[148].w) + floatBitsToInt(fp_c3.data[148].z) << 2;
    temp_789 = (-(clamp(fma(clamp(0.0 + temp_114, 0.0, 1.0), -0.5, 0.5), 0.0, 1.0))) + 1.0;
    temp_790 = temp_187 * 0.0199999996;
    temp_791 = clamp(0.0 + temp_187, 0.0, 1.0);
    temp_792 = clamp(fma(clamp(((-(temp_23)) + (-(fp_c6.data[61].x))) * fp_c6.data[61].y, 0.0, 1.0) * fp_c3.data[41].x, (-(temp_787)) + 1.0, ((-(temp_786)) + 1.0) * fp_c3.data[41].y), 0.0, 1.0);
    temp_793 = (-(temp_792)) + 1.0;
    temp_794 = min(int(fp_s0.data[int(uint(temp_788) >> 2)]), floatBitsToInt(fp_c6.data[113].x)) + 1;
    temp_795 = temp_794 > 0;
    temp_796 = clamp(0.0 + fma((-(temp_211)), temp_179, fma((-(temp_210)), temp_176, (-(temp_209 * temp_175)))), 0.0, 1.0);
    temp_797 = temp_793;
    temp_798 = intBitsToFloat(temp_788);
    temp_799 = temp_792;
    temp_800 = temp_779;
    temp_801 = temp_780;
    temp_802 = temp_781;
    temp_803 = temp_782;
    temp_804 = temp_783;
    if (!temp_795)
    {
        temp_797 = 0.0;
        temp_798 = 0.0;
        temp_799 = 0.0;
    }
    temp_805 = temp_797;
    temp_806 = temp_798;
    temp_807 = temp_799;
    temp_808 = temp_805;
    temp_809 = temp_806;
    temp_810 = temp_807;
    if (!(!temp_795))
    {
        temp_811 = 0;
        temp_812 = 0.0;
        temp_813 = 0.0;
        temp_814 = 0.0;
        temp_815 = 0.0;
        temp_816 = 0.0;
        temp_817 = 0.0;
        temp_818 = 0.0;
        temp_819 = 0.0;
        temp_820 = 0.0;
        temp_821 = 0;
        temp_822 = 0;
        temp_823 = 0;
        temp_824 = 0.0;
        temp_825 = 0;
        temp_826 = 0;
        temp_827 = 0;
        temp_828 = 0.0;
        temp_829 = 0.0;
        temp_830 = 0.0;
        temp_831 = 0.0;
        temp_832 = 0.0;
        do
        {
            temp_833 = temp_811;
            temp_834 = temp_800;
            temp_835 = temp_812;
            temp_836 = temp_813;
            temp_837 = temp_814;
            temp_838 = temp_815;
            temp_839 = temp_816;
            temp_840 = temp_817;
            temp_841 = temp_818;
            temp_842 = temp_819;
            temp_843 = temp_801;
            temp_844 = temp_802;
            temp_845 = temp_803;
            temp_846 = temp_820;
            temp_847 = temp_821;
            temp_848 = temp_822;
            temp_849 = temp_823;
            temp_850 = temp_824;
            temp_851 = temp_825;
            temp_852 = temp_826;
            temp_853 = temp_827;
            temp_854 = temp_828;
            temp_855 = temp_829;
            temp_856 = temp_830;
            temp_857 = temp_831;
            temp_858 = temp_832;
            temp_859 = temp_804;
            temp_860 = temp_833 != 0;
            temp_861 = temp_836;
            temp_862 = temp_835;
            temp_863 = floatBitsToInt(temp_838);
            temp_864 = temp_837;
            temp_865 = temp_834;
            temp_866 = temp_840;
            temp_867 = temp_841;
            temp_868 = temp_842;
            temp_869 = temp_843;
            temp_870 = temp_844;
            temp_871 = temp_845;
            temp_872 = temp_846;
            temp_873 = intBitsToFloat(temp_847);
            temp_874 = intBitsToFloat(temp_848);
            temp_875 = intBitsToFloat(temp_849);
            temp_876 = temp_850;
            temp_877 = intBitsToFloat(temp_851);
            temp_878 = intBitsToFloat(temp_852);
            temp_879 = intBitsToFloat(temp_853);
            temp_880 = temp_854;
            temp_881 = temp_855;
            temp_882 = temp_859;
            temp_883 = temp_856;
            temp_884 = temp_857;
            temp_885 = temp_858;
            if (!temp_860)
            {
                temp_886 = (-(temp_210)) + (-(fp_c6.data[23].y));
                temp_887 = (-(temp_209)) + (-(fp_c6.data[23].x));
                temp_888 = (-(temp_211)) + (-(fp_c6.data[23].z));
                temp_889 = inversesqrt(fma(temp_888, temp_888, fma(temp_887, temp_887, temp_886 * temp_886)));
                temp_890 = temp_886 * temp_889;
                temp_891 = temp_887 * temp_889;
                temp_892 = temp_888 * temp_889;
                temp_866 = temp_101;
                temp_867 = 1.0;
                temp_868 = clamp(fma(temp_892, (-(fp_c6.data[23].z)), fma(temp_891, (-(fp_c6.data[23].x)), temp_890 * (-(fp_c6.data[23].y)))), 0.0, 1.0);
                temp_893 = 1;
                temp_881 = clamp(fma(temp_179, temp_892, fma(temp_175, temp_891, temp_176 * temp_890)), 0.0, 1.0);
                temp_894 = clamp(fma(temp_179, (-(fp_c6.data[23].z)), fma(temp_175, (-(fp_c6.data[23].x)), temp_176 * (-(fp_c6.data[23].y)))), 0.0, 1.0);
                temp_895 = temp_796;
                temp_896 = clamp(fma(min(min((-(max(temp_197, temp_777))) + 1.0, 1.0), 1.0), temp_793, fp_c7.data[0].z), 0.0, 1.0) * fp_c7.data[0].y;
                temp_897 = temp_99;
                temp_898 = temp_100;
            }
            else
            {
                temp_899 = int(fp_s0.data[int(uint(temp_788 + 4) >> 2)]) + 0x3FFFFFFF + temp_833 + floatBitsToInt(fp_c3.data[149].x) << 2;
                temp_900 = temp_899 + floatBitsToInt(fp_c0.data[81].x);
                temp_901 = uintBitsToFloat(fp_s0.data[int(uint(temp_899) >> 2)]);
                temp_902 = uintBitsToFloat(fp_s1.data[int(uint(floatBitsToInt(temp_901) * 96 + 16) >> 2)]);
                temp_903 = floatBitsToInt(temp_902) != 5;
                temp_904 = intBitsToFloat(floatBitsToInt(fp_c0.data[81].y) + (uint(temp_900) < uint(temp_899) ? 1 : 0));
                temp_905 = intBitsToFloat(temp_900);
                temp_865 = floatBitsToInt(temp_901);
                if (!temp_903)
                {
                    temp_904 = temp_836;
                    temp_861 = temp_837;
                    temp_862 = temp_838;
                    temp_863 = 0;
                    temp_864 = temp_839;
                    temp_905 = temp_835;
                }
                temp_906 = temp_904;
                temp_907 = temp_861;
                temp_908 = temp_862;
                temp_909 = temp_863;
                temp_910 = temp_864;
                temp_911 = temp_905;
                temp_893 = temp_909;
                temp_894 = temp_910;
                temp_895 = temp_908;
                temp_896 = temp_907;
                temp_897 = temp_911;
                temp_898 = temp_906;
                if (!(!temp_903))
                {
                    temp_912 = floatBitsToInt(temp_901) * 96 + 32;
                    temp_913 = temp_912 + 16;
                    temp_914 = temp_912 + 32;
                    temp_915 = temp_912 + 48;
                    temp_916 = uintBitsToFloat(fp_s1.data[int(uint(temp_912 + 64 + 4) >> 2)]);
                    temp_917 = uintBitsToFloat(fp_s1.data[int(uint(temp_912) >> 2)]);
                    temp_918 = uintBitsToFloat(fp_s1.data[int(uint(temp_912 + 4) >> 2)]);
                    temp_919 = uintBitsToFloat(fp_s1.data[int(uint(temp_912 + 8) >> 2)]);
                    temp_920 = uintBitsToFloat(fp_s1.data[int(uint(temp_912 + 12) >> 2)]);
                    temp_921 = uintBitsToFloat(fp_s1.data[int(uint(temp_913) >> 2)]);
                    temp_922 = uintBitsToFloat(fp_s1.data[int(uint(temp_913 + 4) >> 2)]);
                    temp_923 = uintBitsToFloat(fp_s1.data[int(uint(temp_913 + 8) >> 2)]);
                    temp_924 = uintBitsToFloat(fp_s1.data[int(uint(temp_913 + 12) >> 2)]);
                    temp_925 = uintBitsToFloat(fp_s1.data[int(uint(temp_914) >> 2)]);
                    temp_926 = uintBitsToFloat(fp_s1.data[int(uint(temp_914 + 4) >> 2)]);
                    temp_927 = uintBitsToFloat(fp_s1.data[int(uint(temp_914 + 8) >> 2)]);
                    temp_928 = uintBitsToFloat(fp_s1.data[int(uint(temp_914 + 12) >> 2)]);
                    temp_929 = uintBitsToFloat(fp_s1.data[int(uint(temp_915 + 4) >> 2)]);
                    temp_930 = uintBitsToFloat(fp_s1.data[int(uint(temp_915 + 8) >> 2)]);
                    temp_931 = uintBitsToFloat(fp_s1.data[int(uint(temp_915 + 12) >> 2)]);
                    temp_932 = temp_928;
                    temp_933 = temp_924;
                    temp_934 = temp_931;
                    temp_935 = floatBitsToInt(temp_928);
                    temp_936 = floatBitsToInt(temp_931);
                    temp_866 = temp_919;
                    temp_869 = floatBitsToInt(temp_929);
                    temp_870 = floatBitsToInt(temp_930);
                    temp_871 = floatBitsToInt(temp_931);
                    temp_897 = temp_917;
                    temp_898 = temp_918;
                    if (!(floatBitsToInt(temp_902) != 0))
                    {
                        temp_937 = temp_33 + (-(temp_922));
                        temp_938 = temp_14 + (-(temp_921));
                        temp_939 = temp_16 + (-(temp_923));
                        temp_940 = fma(temp_939, temp_939, fma(temp_938, temp_938, temp_937 * temp_937));
                        temp_941 = temp_937 * inversesqrt(temp_940);
                        temp_942 = temp_938 * inversesqrt(temp_940);
                        temp_943 = temp_939 * inversesqrt(temp_940);
                        temp_944 = (-(temp_210)) + (-(temp_941));
                        temp_945 = (-(temp_209)) + (-(temp_942));
                        temp_946 = (-(temp_211)) + (-(temp_943));
                        temp_947 = fma(temp_946, temp_946, fma(temp_945, temp_945, temp_944 * temp_944));
                        temp_948 = temp_920 * sqrt(temp_940) * (temp_920 * sqrt(temp_940));
                        temp_949 = clamp(fma(temp_179, (-(temp_943)), fma(temp_175, (-(temp_942)), temp_176 * (-(temp_941)))), 0.0, 1.0);
                        temp_950 = temp_944 * inversesqrt(temp_947);
                        temp_951 = temp_945 * inversesqrt(temp_947);
                        temp_952 = temp_946 * inversesqrt(temp_947);
                        temp_953 = clamp(fma((-(temp_948)), temp_948, 1.0), 0.0, 1.0) * clamp(fma((-(temp_948)), temp_948, 1.0), 0.0, 1.0) * (1.0 / fma(temp_927, temp_940, fma(temp_926, sqrt(temp_940), temp_925)));
                        temp_954 = clamp(fma((-(temp_943)), temp_952, fma((-(temp_942)), temp_951, temp_941 * (-(temp_950)))), 0.0, 1.0);
                        temp_955 = clamp(fma(temp_179, temp_952, fma(temp_175, temp_951, temp_176 * temp_950)), 0.0, 1.0);
                        temp_865 = floatBitsToInt(temp_951);
                        temp_867 = temp_953;
                        temp_868 = temp_954;
                        temp_869 = floatBitsToInt(temp_950);
                        temp_870 = floatBitsToInt(temp_946);
                        temp_871 = floatBitsToInt(temp_947);
                        temp_872 = temp_953;
                        temp_873 = 1.0;
                        temp_874 = temp_917;
                        temp_875 = temp_918;
                        temp_876 = temp_919;
                        temp_877 = temp_796;
                        temp_878 = temp_949;
                        temp_879 = temp_955;
                        temp_880 = temp_954;
                        temp_893 = 1;
                        temp_881 = temp_955;
                        temp_894 = temp_949;
                        temp_895 = temp_796;
                        temp_896 = 1.0;
                        temp_882 = floatBitsToInt(temp_942);
                    }
                    else if (!(floatBitsToInt(temp_902) != 1))
                    {
                        temp_956 = temp_33 + (-(temp_922));
                        temp_957 = temp_14 + (-(temp_921));
                        temp_958 = temp_16 + (-(temp_923));
                        temp_959 = fma(temp_958, temp_958, fma(temp_957, temp_957, temp_956 * temp_956));
                        temp_960 = temp_956 * inversesqrt(temp_959);
                        temp_961 = temp_957 * inversesqrt(temp_959);
                        temp_962 = temp_958 * inversesqrt(temp_959);
                        temp_963 = (-(temp_210)) + (-(temp_960));
                        temp_964 = (-(temp_209)) + (-(temp_961));
                        temp_965 = (-(temp_211)) + (-(temp_962));
                        temp_966 = fma(temp_930, temp_962, fma(uintBitsToFloat(fp_s1.data[int(uint(temp_915) >> 2)]), temp_961, temp_929 * temp_960));
                        temp_967 = clamp(sqrt(temp_959) * (1.0 / temp_916), 0.0, 1.0);
                        temp_968 = inversesqrt(fma(temp_965, temp_965, fma(temp_964, temp_964, temp_963 * temp_963)));
                        temp_969 = !(temp_966 < temp_928);
                        temp_970 = temp_967 * temp_967;
                        temp_971 = temp_963 * temp_968;
                        temp_972 = temp_964 * temp_968;
                        temp_973 = temp_965 * temp_968;
                        temp_974 = temp_968;
                        temp_975 = temp_960;
                        temp_976 = temp_966;
                        if (!temp_969)
                        {
                            temp_974 = 0.0;
                        }
                        temp_977 = temp_974;
                        temp_978 = temp_960 * (-(temp_971));
                        temp_979 = temp_977;
                        temp_980 = temp_977;
                        temp_869 = floatBitsToInt(temp_978);
                        if (!(!temp_969))
                        {
                            temp_981 = !(temp_924 < temp_966);
                            if (temp_981)
                            {
                                temp_932 = (-(temp_928)) + temp_966;
                                temp_933 = temp_924 + (-(temp_928));
                            }
                            temp_982 = temp_932;
                            temp_983 = temp_933;
                            temp_984 = temp_977;
                            temp_985 = temp_982;
                            if (temp_981)
                            {
                                temp_984 = 1.0 / temp_983;
                            }
                            temp_986 = temp_984;
                            if (temp_981)
                            {
                                temp_979 = temp_986;
                            }
                            temp_987 = temp_979;
                            temp_988 = temp_987;
                            if (temp_981)
                            {
                                temp_985 = clamp(temp_982 * temp_987, 0.0, 1.0);
                            }
                            temp_989 = temp_985;
                            temp_935 = floatBitsToInt(temp_989);
                            if (!temp_981)
                            {
                                temp_988 = 1.0;
                            }
                            temp_990 = temp_988;
                            temp_991 = temp_960;
                            temp_992 = temp_990;
                            if (temp_981)
                            {
                                temp_991 = log2(abs(temp_989));
                            }
                            temp_993 = temp_991;
                            if (temp_981)
                            {
                                temp_975 = temp_993;
                            }
                            temp_994 = temp_975;
                            if (temp_981)
                            {
                                temp_934 = temp_931 * temp_994;
                            }
                            temp_995 = temp_934;
                            temp_996 = temp_990;
                            temp_936 = floatBitsToInt(temp_995);
                            if (temp_981)
                            {
                                temp_996 = exp2(temp_995);
                            }
                            temp_997 = temp_996;
                            if (temp_981)
                            {
                                temp_992 = temp_997;
                            }
                            temp_998 = temp_992;
                            temp_980 = temp_998;
                        }
                        temp_999 = temp_935;
                        temp_1000 = temp_936;
                        temp_1001 = temp_980;
                        temp_1002 = temp_1001 > 0.0;
                        temp_1003 = clamp(fma((-(temp_962)), temp_973, fma((-(temp_961)), temp_972, temp_978)), 0.0, 1.0);
                        temp_1004 = clamp(fma(temp_179, (-(temp_962)), fma(temp_175, (-(temp_961)), temp_176 * (-(temp_960)))), 0.0, 1.0);
                        temp_1005 = clamp(fma(temp_179, temp_973, fma(temp_175, temp_972, temp_176 * temp_971)), 0.0, 1.0);
                        temp_865 = temp_999;
                        temp_870 = floatBitsToInt(temp_1004);
                        temp_871 = temp_1000;
                        temp_874 = temp_917;
                        temp_875 = temp_918;
                        temp_876 = temp_919;
                        temp_879 = temp_1005;
                        temp_880 = temp_1003;
                        temp_882 = floatBitsToInt(temp_1001);
                        if (!temp_1002)
                        {
                            temp_976 = 0.0;
                        }
                        temp_1006 = temp_976;
                        temp_1007 = temp_1006;
                        if (!(!temp_1002))
                        {
                            temp_1008 = temp_920 * sqrt(temp_959) * (temp_920 * sqrt(temp_959));
                            temp_1007 = clamp(fma((-(temp_1008)), temp_1008, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1008)), temp_1008, 1.0), 0.0, 1.0) * (1.0 / fma(temp_927, temp_959, fma(temp_926, sqrt(temp_959), temp_925))) * temp_1001;
                        }
                        temp_1009 = temp_1007;
                        temp_1010 = (temp_916 != 0.0 ? temp_970 * (temp_970 * temp_970) * fma(temp_967, -6.0, 7.0) : 1.0) * temp_1009;
                        temp_867 = temp_1010;
                        temp_868 = temp_1003;
                        temp_872 = temp_1010;
                        temp_873 = 1.0;
                        temp_877 = temp_796;
                        temp_878 = temp_1004;
                        temp_893 = 1;
                        temp_881 = temp_1005;
                        temp_894 = temp_1004;
                        temp_895 = temp_796;
                        temp_896 = 1.0;
                    }
                    else
                    {
                        temp_1011 = fp_c5.data[15].x * fp_c5.data[15].x;
                        temp_1012 = fma((-(temp_211)), temp_179, fma((-(temp_210)), temp_176, (-(temp_209 * temp_175))));
                        temp_865 = floatBitsToInt(temp_1012);
                        if (!(floatBitsToInt(temp_902) != 2))
                        {
                            temp_1013 = temp_33 + (-(temp_922));
                            temp_1014 = temp_14 + (-(temp_921));
                            temp_1015 = temp_16 + (-(temp_923));
                            temp_1016 = temp_1012 * 2.0;
                            temp_1017 = fma(temp_175, temp_1016, temp_209);
                            temp_1018 = fma(temp_179, temp_1016, temp_211);
                            temp_1019 = fma(temp_1015, temp_1015, fma(temp_1014, temp_1014, temp_1013 * temp_1013));
                            temp_1020 = temp_920 * sqrt(temp_1019) * (temp_920 * sqrt(temp_1019));
                            temp_1021 = sqrt(temp_1019) * inversesqrt(temp_1019);
                            temp_1022 = fma(temp_176, temp_1016, temp_210);
                            temp_1023 = temp_1014 * temp_1021;
                            temp_1024 = temp_1013 * temp_1021;
                            temp_1025 = temp_1015 * temp_1021;
                            temp_1026 = fma((-(temp_1025)), temp_1018, fma((-(temp_1024)), temp_1022, (-(temp_1023 * temp_1017))));
                            temp_1027 = fma(temp_1022, temp_1026, temp_1024);
                            temp_1028 = fma(temp_1017, temp_1026, temp_1023);
                            temp_1029 = fma(temp_1018, temp_1026, temp_1025);
                            temp_1030 = temp_924 * sqrt(temp_1019);
                            temp_1031 = clamp(0.0 + 1.0 / (temp_924 * sqrt(fma(temp_1029, temp_1029, fma(temp_1028, temp_1028, temp_1027 * temp_1027)))), 0.0, 1.0);
                            temp_1032 = fma(temp_1027, temp_1031, (-(temp_1024)));
                            temp_1033 = fma(temp_1028, temp_1031, (-(temp_1023)));
                            temp_1034 = fma(temp_1029, temp_1031, (-(temp_1025)));
                            temp_1035 = inversesqrt(fma(temp_1034, temp_1034, fma(temp_1033, temp_1033, temp_1032 * temp_1032)));
                            temp_1036 = temp_1032 * temp_1035;
                            temp_1037 = temp_1033 * temp_1035;
                            temp_1038 = temp_1034 * temp_1035;
                            temp_1039 = 1.0 / clamp(fma(1.0 / temp_1030, 0.333333343, temp_1011), 0.0, 1.0);
                            temp_1040 = (-(temp_210)) + temp_1036;
                            temp_1041 = (-(temp_209)) + temp_1037;
                            temp_1042 = (-(temp_211)) + temp_1038;
                            temp_1043 = clamp(fma(temp_179, temp_1038, fma(temp_175, temp_1037, temp_176 * temp_1036)), 0.0, 1.0);
                            temp_1044 = inversesqrt(fma(temp_1042, temp_1042, fma(temp_1041, temp_1041, temp_1040 * temp_1040)));
                            temp_1045 = temp_1040 * temp_1044;
                            temp_1046 = temp_1041 * temp_1044;
                            temp_1047 = temp_1042 * temp_1044;
                            temp_1048 = clamp(fma((-(temp_1020)), temp_1020, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1020)), temp_1020, 1.0), 0.0, 1.0) * (temp_1039 * temp_1011 * (temp_1039 * temp_1011) * (1.0 / (max(temp_1030, 1.0) * max(temp_1030, 1.0))));
                            temp_1049 = fma(temp_1037, temp_1046, temp_1036 * temp_1045);
                            temp_1050 = clamp(fma(temp_1038, temp_1047, temp_1049), 0.0, 1.0);
                            temp_1051 = clamp(fma(temp_179, temp_1047, fma(temp_175, temp_1046, temp_176 * temp_1045)), 0.0, 1.0);
                            temp_865 = floatBitsToInt(temp_1045);
                            temp_867 = temp_1048;
                            temp_868 = temp_1050;
                            temp_869 = floatBitsToInt(temp_1039);
                            temp_870 = floatBitsToInt(temp_1049);
                            temp_871 = floatBitsToInt(temp_1031);
                            temp_872 = temp_1048;
                            temp_873 = 1.0;
                            temp_874 = temp_917;
                            temp_875 = temp_918;
                            temp_876 = temp_919;
                            temp_877 = temp_796;
                            temp_878 = temp_1043;
                            temp_879 = temp_1051;
                            temp_880 = temp_1050;
                            temp_893 = 1;
                            temp_881 = temp_1051;
                            temp_894 = temp_1043;
                            temp_895 = temp_796;
                            temp_896 = 1.0;
                            temp_882 = floatBitsToInt(temp_1044);
                        }
                        else
                        {
                            temp_1052 = int(min(uint(floatBitsToInt(temp_902) + -100), 4u)) << 2;
                            temp_1053 = uint(temp_1052 + 32) >> 2;
                            temp_1054 = fp_c1.data[int(temp_1053 >> 2)][int(temp_1053) & 3];
                            temp_882 = temp_1052;
                            if (!(floatBitsToInt(temp_1054) == 0x6360))
                            {
                                temp_1055 = floatBitsToInt(temp_1054) == 0x6930;
                                if (!temp_1055)
                                {
                                    temp_1056 = true;
                                }
                            }
                            if (!temp_1055)
                            {
                                if (!temp_1056)
                                {
                                    temp_1057 = temp_33 + (-(temp_922));
                                    temp_1058 = temp_14 + (-(temp_921));
                                    temp_1059 = temp_16 + (-(temp_923));
                                    temp_1060 = temp_1012 * 2.0;
                                    temp_1061 = fma(temp_175, temp_1060, temp_209);
                                    temp_1062 = fma(temp_176, temp_1060, temp_210);
                                    temp_1063 = fma(temp_1059, temp_1059, fma(temp_1058, temp_1058, temp_1057 * temp_1057));
                                    temp_1064 = temp_920 * sqrt(temp_1063) * (temp_920 * sqrt(temp_1063));
                                    temp_1065 = sqrt(temp_1063) * inversesqrt(temp_1063);
                                    temp_1066 = temp_1058 * temp_1065;
                                    temp_1067 = temp_1057 * temp_1065;
                                    temp_1068 = temp_1059 * temp_1065;
                                    temp_1069 = fma(temp_179, temp_1060, temp_211);
                                    temp_1070 = fma((-(temp_1068)), temp_1069, fma((-(temp_1067)), temp_1062, (-(temp_1066 * temp_1061))));
                                    temp_1071 = fma(temp_1062, temp_1070, temp_1067);
                                    temp_1072 = fma(temp_1061, temp_1070, temp_1066);
                                    temp_1073 = fma(temp_1069, temp_1070, temp_1068);
                                    temp_1074 = clamp(0.0 + 1.0 / (temp_924 * sqrt(fma(temp_1073, temp_1073, fma(temp_1072, temp_1072, temp_1071 * temp_1071)))), 0.0, 1.0);
                                    temp_1075 = fma(temp_1071, temp_1074, (-(temp_1067)));
                                    temp_1076 = fma(temp_1072, temp_1074, (-(temp_1066)));
                                    temp_1077 = fma(temp_1073, temp_1074, (-(temp_1068)));
                                    temp_1078 = 1.0 / clamp(fma(1.0 / (temp_924 * sqrt(temp_1063)), 0.333333343, temp_1011), 0.0, 1.0);
                                    temp_1079 = inversesqrt(fma(temp_1077, temp_1077, fma(temp_1076, temp_1076, temp_1075 * temp_1075)));
                                    temp_1080 = temp_1075 * temp_1079;
                                    temp_1081 = temp_1077 * temp_1079;
                                    temp_1082 = temp_1076 * temp_1079;
                                    temp_1083 = (-(temp_210)) + temp_1080;
                                    temp_1084 = (-(temp_211)) + temp_1081;
                                    temp_1085 = (-(temp_209)) + temp_1082;
                                    temp_1086 = clamp(fma(temp_179, temp_1081, fma(temp_175, temp_1082, temp_176 * temp_1080)), 0.0, 1.0);
                                    temp_1087 = inversesqrt(fma(temp_1084, temp_1084, fma(temp_1085, temp_1085, temp_1083 * temp_1083)));
                                    temp_1088 = clamp(fma((-(temp_1064)), temp_1064, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1064)), temp_1064, 1.0), 0.0, 1.0) * (temp_1078 * temp_1011 * (temp_1078 * temp_1011) * (fma(clamp(fma(fp_c5.data[15].x, 2.12765956, -0.0638297871), 0.0, 1.0), 0.670000017, 0.0299999993) * (1.0 / fma(max((-(temp_916)) + sqrt(temp_1063), 0.00100000005), max((-(temp_916)) + sqrt(temp_1063), 0.00100000005), 1.0))));
                                    temp_1089 = temp_1083 * temp_1087;
                                    temp_1090 = temp_1085 * temp_1087;
                                    temp_1091 = temp_1084 * temp_1087;
                                    temp_1092 = clamp(fma(temp_1081, temp_1091, fma(temp_1082, temp_1090, temp_1080 * temp_1089)), 0.0, 1.0);
                                    temp_1093 = clamp(fma(temp_179, temp_1091, fma(temp_175, temp_1090, temp_176 * temp_1089)), 0.0, 1.0);
                                    temp_865 = floatBitsToInt(temp_1084);
                                    temp_867 = temp_1088;
                                    temp_868 = temp_1092;
                                    temp_869 = floatBitsToInt(temp_1089);
                                    temp_870 = floatBitsToInt(fp_c5.data[15].x);
                                    temp_871 = floatBitsToInt(temp_1078);
                                    temp_872 = temp_1088;
                                    temp_873 = 1.0;
                                    temp_874 = temp_917;
                                    temp_875 = temp_918;
                                    temp_876 = temp_919;
                                    temp_877 = temp_796;
                                    temp_878 = temp_1086;
                                    temp_879 = temp_1093;
                                    temp_880 = temp_1092;
                                    temp_893 = 1;
                                    temp_881 = temp_1093;
                                    temp_894 = temp_1086;
                                    temp_895 = temp_796;
                                    temp_896 = 1.0;
                                    temp_882 = 0x3F2B851F;
                                }
                            }
                            if (false || temp_1056 || temp_1055)
                            {
                                if (!temp_1056 || temp_1055)
                                {
                                    temp_1055 = false;
                                    temp_866 = 0.0;
                                    temp_867 = 0.0;
                                    temp_868 = 0.0;
                                    temp_872 = 0.0;
                                    temp_873 = 0.0;
                                    temp_874 = 0.0;
                                    temp_875 = 0.0;
                                    temp_876 = 0.0;
                                    temp_877 = 0.0;
                                    temp_878 = 0.0;
                                    temp_879 = 0.0;
                                    temp_880 = 0.0;
                                    temp_893 = 0;
                                    temp_881 = 0.0;
                                    temp_894 = 0.0;
                                    temp_895 = 0.0;
                                    temp_896 = 0.0;
                                    temp_897 = 0.0;
                                    temp_898 = 0.0;
                                }
                                if (false || temp_1056)
                                {
                                    temp_1056 = false;
                                    if (!(!(floatBitsToInt(temp_902) != 103)))
                                    {
                                        temp_866 = temp_850;
                                        temp_867 = temp_846;
                                        temp_868 = temp_854;
                                        temp_893 = 0;
                                        temp_881 = intBitsToFloat(temp_853);
                                        temp_894 = intBitsToFloat(temp_852);
                                        temp_895 = intBitsToFloat(temp_851);
                                        temp_896 = intBitsToFloat(temp_847);
                                        temp_897 = intBitsToFloat(temp_848);
                                        temp_898 = intBitsToFloat(temp_849);
                                    }
                                    else
                                    {
                                        temp_1094 = temp_33 + (-(temp_922));
                                        temp_1095 = temp_14 + (-(temp_921));
                                        temp_1096 = temp_16 + (-(temp_923));
                                        temp_1097 = inversesqrt(fma(temp_1096, temp_1096, fma(temp_1095, temp_1095, temp_1094 * temp_1094)));
                                        temp_1098 = temp_1094 * temp_1097;
                                        temp_1099 = temp_1095 * temp_1097;
                                        temp_1100 = temp_1096 * temp_1097;
                                        temp_1101 = (-(temp_210)) + (-(temp_1098));
                                        temp_1102 = (-(temp_209)) + (-(temp_1099));
                                        temp_1103 = (-(temp_211)) + (-(temp_1100));
                                        temp_1104 = fma(temp_175, (-(temp_1099)), temp_176 * (-(temp_1098)));
                                        temp_1105 = clamp(fma(temp_179, (-(temp_1100)), temp_1104), 0.0, 1.0);
                                        temp_1106 = inversesqrt(fma(temp_1103, temp_1103, fma(temp_1102, temp_1102, temp_1101 * temp_1101)));
                                        temp_1107 = temp_1101 * temp_1106;
                                        temp_1108 = temp_1102 * temp_1106;
                                        temp_1109 = temp_1103 * temp_1106;
                                        temp_1110 = clamp(fma((-(temp_1100)), temp_1109, fma((-(temp_1099)), temp_1108, temp_1098 * (-(temp_1107)))), 0.0, 1.0);
                                        temp_1111 = clamp(fma(temp_179, temp_1109, fma(temp_175, temp_1108, temp_176 * temp_1107)), 0.0, 1.0);
                                        temp_867 = 0.0;
                                        temp_868 = temp_1110;
                                        temp_872 = 0.0;
                                        temp_873 = 1.0;
                                        temp_874 = temp_917;
                                        temp_875 = temp_918;
                                        temp_876 = temp_919;
                                        temp_877 = temp_796;
                                        temp_878 = temp_1105;
                                        temp_879 = temp_1111;
                                        temp_880 = temp_1110;
                                        temp_893 = 1;
                                        temp_881 = temp_1111;
                                        temp_894 = temp_1105;
                                        temp_895 = temp_796;
                                        temp_896 = 1.0;
                                        temp_882 = floatBitsToInt(temp_1104);
                                    }
                                }
                            }
                        }
                    }
                }
            }
            temp_1112 = temp_865;
            temp_1113 = temp_866;
            temp_1114 = temp_867;
            temp_1115 = temp_868;
            temp_1116 = temp_869;
            temp_1117 = temp_870;
            temp_1118 = temp_871;
            temp_1119 = temp_872;
            temp_1120 = floatBitsToInt(temp_873);
            temp_1121 = floatBitsToInt(temp_874);
            temp_1122 = floatBitsToInt(temp_875);
            temp_1123 = temp_876;
            temp_1124 = floatBitsToInt(temp_877);
            temp_1125 = floatBitsToInt(temp_878);
            temp_1126 = floatBitsToInt(temp_879);
            temp_1127 = temp_880;
            temp_1128 = temp_893;
            temp_1129 = temp_881;
            temp_1130 = temp_894;
            temp_1131 = temp_895;
            temp_1132 = temp_896;
            temp_1133 = temp_897;
            temp_1134 = temp_898;
            temp_1135 = temp_882;
            temp_817 = temp_1113;
            temp_818 = temp_1114;
            temp_819 = temp_1115;
            temp_820 = temp_1119;
            temp_821 = temp_1120;
            temp_822 = temp_1121;
            temp_823 = temp_1122;
            temp_824 = temp_1123;
            temp_825 = temp_1124;
            temp_826 = temp_1125;
            temp_827 = temp_1126;
            temp_828 = temp_1127;
            temp_829 = temp_1129;
            temp_1136 = temp_1112;
            temp_1137 = temp_1116;
            temp_1138 = temp_1117;
            temp_1139 = temp_1118;
            temp_1140 = temp_1135;
            if (!(!((temp_1128 & 1) != 0)))
            {
                temp_1141 = fp_c5.data[15].x * fp_c5.data[15].x;
                temp_1142 = fma(0.5, fp_c5.data[15].x, 0.5) * fma(0.5, fp_c5.data[15].x, 0.5) * 0.5;
                temp_1143 = (-(temp_1142)) + 1.0;
                temp_1144 = 1.0 / fma(temp_1143, temp_1131, temp_1142);
                temp_1145 = (-(temp_790)) + temp_791;
                temp_1146 = 1.0 / max(fma(fma(temp_1141 * temp_1141, temp_1129, (-(temp_1129))), temp_1129, 1.0), 9.99999997E-07) * temp_1141 * (1.0 / max(fma(fma(temp_1141 * temp_1141, temp_1129, (-(temp_1129))), temp_1129, 1.0), 9.99999997E-07) * temp_1141) * 0.318309873 * max(0.0, 1.0 / fma(temp_1143, temp_1130, temp_1142) * temp_1144 * 0.25);
                temp_1147 = temp_1146 * temp_1130;
                temp_1148 = fma(exp2(fma(temp_1115, -5.55472994, -6.98316002) * temp_1115), temp_1145, temp_790) * temp_1147 * ((temp_860 ? temp_789 * fma(temp_778, 0.800000012, 0.200000003) : 1.0) * temp_1114);
                temp_1149 = temp_1132 * temp_1148;
                temp_1136 = floatBitsToInt(temp_1145);
                temp_1137 = floatBitsToInt(temp_1144);
                temp_1138 = floatBitsToInt(temp_1148);
                temp_1139 = floatBitsToInt(temp_1146);
                temp_883 = fma(temp_1133, temp_1149, temp_856);
                temp_884 = fma(temp_1134, temp_1149, temp_857);
                temp_885 = fma(temp_1113, temp_1149, temp_858);
                temp_1140 = floatBitsToInt(temp_1147);
            }
            temp_1150 = temp_1136;
            temp_1151 = temp_1137;
            temp_1152 = temp_1138;
            temp_1153 = temp_1139;
            temp_1154 = temp_883;
            temp_1155 = temp_884;
            temp_1156 = temp_885;
            temp_1157 = temp_1140;
            temp_1158 = temp_833 + 1;
            temp_811 = temp_1158;
            temp_800 = temp_1150;
            temp_812 = temp_1133;
            temp_813 = temp_1134;
            temp_814 = temp_1132;
            temp_815 = temp_1131;
            temp_816 = temp_1130;
            temp_801 = temp_1151;
            temp_802 = temp_1152;
            temp_803 = temp_1153;
            temp_830 = temp_1154;
            temp_831 = temp_1155;
            temp_832 = temp_1156;
            temp_804 = temp_1157;
            if (temp_1158 >= temp_794)
            {
                temp_1159 = true;
                if (temp_1159)
                {
                    break;
                }
            }
        }
        while (true);
        temp_1159 = false;
        temp_808 = temp_1155;
        temp_809 = temp_1156;
        temp_810 = temp_1154;
    }
    temp_1160 = temp_808;
    temp_1161 = temp_809;
    temp_1162 = temp_810;
    temp_1163 = log2(fp_c6.data[95].x);
    temp_1164 = sqrt(temp_24) * temp_58;
    temp_1165 = 1.0 / fp_c6.data[95].z;
    temp_1166 = 1.0 / max(abs(temp_69), max(abs(temp_67), abs(temp_140)));
    temp_1167 = 1.0 / (((-(temp_1163)) + log2(fp_c6.data[95].y)) * 0.693147182);
    temp_1168 = gl_FragCoord.y * fp_c3.data[18].w;
    temp_1169 = gl_FragCoord.x * fp_c3.data[18].z;
    temp_1170 = texture(fp_t_tcb_16, vec3(temp_1169 * fp_c6.data[96].x, temp_1168 * fp_c6.data[96].y, exp2(log2(abs(((-(temp_1163)) + log2(min(max((-(temp_1164)), fp_c6.data[95].x), fp_c6.data[95].y))) * 0.693147182 * temp_1167)) * temp_1165) * fp_c6.data[96].z)).x;
    temp_1171 = textureLod(fp_t_tcb_26, vec3(temp_67 * temp_1166, temp_140 * temp_1166, temp_69 * (-(temp_1166))), fp_c5.data[15].x * fp_c6.data[97].x).xyzw;
    temp_1172 = ((-(fp_c5.data[15].x)) + 1.0) * ((-(fp_c5.data[15].x)) + 1.0) * (((-(fp_c5.data[15].x)) + 1.0) * ((-(fp_c5.data[15].x)) + 1.0));
    temp_1173 = clamp(0.0 + min(temp_1172 * fma(temp_1172, 1.89499998, -0.168799996), fma(temp_796, fma(temp_796, fma(temp_796, -5.06899977, 8.40400028), -4.85300016), 0.9903)), 0.0, 1.0);
    temp_1174 = fma(fp_c6.data[94].z, fp_c3.data[0].z, fma(fp_c6.data[94].x, fp_c3.data[0].x, fp_c6.data[94].y * fp_c3.data[0].y));
    temp_1175 = fma(fp_c6.data[94].z, fp_c3.data[1].z, fma(fp_c6.data[94].x, fp_c3.data[1].x, fp_c6.data[94].y * fp_c3.data[1].y));
    temp_1176 = fma(fp_c6.data[94].z, fp_c3.data[2].z, fma(fp_c6.data[94].x, fp_c3.data[2].x, fp_c6.data[94].y * fp_c3.data[2].y));
    temp_1177 = clamp((temp_1170 + max(0.0, (-(temp_1164)) + (-(fp_c6.data[95].y)))) * (1.0 / (-(temp_1164))), 0.0, 1.0);
    temp_1178 = fma(min(fma(in_attr14.z, 0.032271646, fma(in_attr14.x, 0.0843181387, in_attr14.y * 0.165476814)) * (1.0 / uintBitsToFloat(fp_s2.data[35])), 1.0) + -1.0, fp_c6.data[68].x, 1.0);
    if (!(0.0 != fp_c6.data[101].z))
    {
        temp_1179 = clamp(fma(fma(temp_58, temp_1176, fma(temp_52, temp_1174, temp_54 * temp_1175)), -0.5, 0.5), 0.0, 1.0);
        temp_1180 = log2(abs((-(clamp(fma(sqrt(temp_24), fp_c6.data[100].x, (-(fp_c6.data[100].y))), 0.0, 1.0))) + 1.0));
        temp_1181 = texture(fp_t_tcb_28, vec2(fma(sqrt((-(temp_1179)) + 1.0) * 0.636619747, (-(fma(temp_1179, fma(temp_1179, fma(temp_1179, -0.0187292993, 0.0742609948), -0.212114394), 1.57072878))), 1.0), fma(fma(exp2(temp_1180 * fp_c6.data[102].y), (-(fp_c6.data[102].w)) + 1.0, fp_c6.data[102].w), 0.5, 0.5))).xyz;
        temp_1182 = clamp(((-(exp2(temp_1180 * fp_c6.data[102].x))) + 1.0) * fp_c6.data[102].z, 0.0, 1.0);
        temp_1183 = clamp(((-(exp2(log2(abs((-(clamp(fma(sqrt(temp_24), fp_c6.data[101].x, (-(fp_c6.data[101].y))), 0.0, 1.0))) + 1.0)) * fp_c6.data[103].x))) + 1.0) * fma((-(exp2(log2(abs(clamp(0.0 + (-(temp_54)), 0.0, 1.0))) * fp_c6.data[103].z))), fp_c6.data[103].w, 1.0) * fp_c6.data[104].w, 0.0, 1.0);
        temp_1184 = (-(temp_1183)) + 1.0;
        temp_1185 = temp_1182 * temp_1184;
        temp_1186 = fma(temp_1181.y, temp_1185, temp_1183 * fp_c6.data[104].y);
        temp_1187 = fma(temp_1181.x, temp_1185, temp_1183 * fp_c6.data[104].x);
        temp_1188 = fma(temp_1181.z, temp_1185, temp_1183 * fp_c6.data[104].z);
        temp_1189 = temp_1177 * fma((-((-(temp_1182)) + 1.0)), temp_1184, 1.0);
    }
    else
    {
        temp_1190 = fma((-(temp_1175)) + (-(fp_c3.data[1].y)), fp_c6.data[100].z, temp_1175);
        temp_1191 = fma((-(temp_1174)) + (-(fp_c3.data[0].y)), fp_c6.data[100].z, temp_1174);
        temp_1192 = fma((-(temp_1176)) + (-(fp_c3.data[2].y)), fp_c6.data[100].z, temp_1176);
        temp_1193 = inversesqrt(fma(temp_1192, temp_1192, fma(temp_1191, temp_1191, temp_1190 * temp_1190)));
        temp_1194 = fma(temp_58, temp_1192 * temp_1193, fma(temp_52, temp_1191 * temp_1193, temp_54 * (temp_1190 * temp_1193)));
        temp_1195 = clamp(fma(temp_1194, -0.5, 0.5), 0.0, 1.0);
        temp_1196 = texture(fp_t_tcb_28, vec2(fma(sqrt((-(temp_1195)) + 1.0) * 0.636619747, (-(fma(temp_1195, fma(temp_1195, fma(temp_1195, -0.0187292993, 0.0742609948), -0.212114394), 1.57072878))), 1.0), fma(exp2(log2(abs(fma(clamp(0.0 + temp_210, 0.0, 1.0), 0.5, 0.5))) * fp_c6.data[102].y), 0.5, 0.5))).xyz;
        temp_1197 = 1.0 / fp_c6.data[100].x;
        temp_1198 = (1.0 + fp_c6.data[100].y) * temp_1197;
        temp_1199 = temp_1198 * exp2(exp2(log2(abs(1.0 / max(fp_c6.data[102].x, 0.100000001) * 30.0)) * 0.5) * log2(abs(max(0.0, fma((-(temp_1197)), fp_c6.data[100].y, sqrt(temp_24))) * (1.0 / temp_1198)))) * fma(fma(temp_1194, 0.5, 0.5), -1.0 + fp_c6.data[100].w, 1.0) * (fp_c6.data[102].z * 1.17647052);
        temp_1200 = exp2(temp_1199 * -0.000216404267);
        temp_1201 = 1.0 / min(max((-(temp_1200)) + 1.0, 9.99999975E-05), 1.0);
        temp_1202 = temp_1177 * clamp(((-(exp2(log2(abs((-(clamp(fma(sqrt(temp_24), fp_c6.data[101].x, (-(fp_c6.data[101].y))), 0.0, 1.0))) + 1.0)) * fp_c6.data[103].x))) + 1.0) * fma((-(exp2(log2(abs(clamp(0.0 + (-(temp_54)), 0.0, 1.0))) * fp_c6.data[103].z))), fp_c6.data[103].w, 1.0) * fp_c6.data[104].w, 0.0, 1.0);
        temp_1203 = ((-(exp2(temp_1177 * (temp_1199 * -0.000150000007) * 1.44269502))) + 1.0) * 1.33333325;
        temp_1204 = temp_1201 * temp_1203;
        temp_1205 = temp_1196.y * temp_1204;
        temp_1206 = temp_1196.x * temp_1204;
        temp_1207 = temp_1196.z * temp_1203 * temp_1201;
        temp_1208 = fma(temp_1202, (-(temp_1205)) + fp_c6.data[104].y, temp_1205);
        temp_1209 = fma(temp_1202, (-(temp_1206)) + fp_c6.data[104].x, temp_1206);
        temp_1210 = fma((-(temp_1200)), (-(temp_1202)) + 1.0, 1.0);
        temp_1211 = fma(temp_1202, (-(temp_1207)) + fp_c6.data[104].z, temp_1207);
        temp_1212 = fma(temp_1209, 0.298911989, temp_1208 * 0.586610973);
        temp_1213 = fma(temp_1211, 0.114478, temp_1212);
        temp_1214 = temp_1213 > 5.0;
        temp_1215 = temp_1202;
        temp_1216 = temp_1212;
        temp_1217 = temp_1208;
        temp_1218 = temp_1209;
        temp_1219 = temp_1211;
        if (!temp_1214)
        {
            temp_1215 = temp_1210;
        }
        temp_1220 = temp_1215;
        temp_1221 = temp_1220;
        if (!(!temp_1214))
        {
            temp_1222 = temp_1213 + -5.0;
            temp_1223 = abs(temp_1222) > 1.0;
            if (!temp_1223)
            {
                temp_1216 = -0.0 + abs(temp_1222);
            }
            temp_1224 = temp_1216;
            temp_1225 = temp_1224;
            temp_1226 = temp_1224;
            if (temp_1223)
            {
                temp_1225 = 1.0 / abs(temp_1222);
            }
            temp_1227 = temp_1225;
            if (temp_1223)
            {
                temp_1226 = temp_1227;
            }
            temp_1228 = temp_1226;
            temp_1229 = temp_1228 * temp_1228;
            temp_1230 = fma(temp_1229 * fma(temp_1229, fma(temp_1229, -0.823362947, -5.67486715), -6.5655551) * temp_1228, 1.0 / fma(temp_1229, fma(temp_1229, temp_1229 + 11.3353882, 28.8424683), 19.6966705), temp_1228);
            temp_1231 = floatBitsToInt(temp_1230);
            temp_1221 = temp_1210;
            if (temp_1223)
            {
                temp_1231 = floatBitsToInt((-(temp_1230)) + 1.57079637);
            }
            temp_1232 = temp_1231;
            temp_1233 = intBitsToFloat(temp_1232);
            if (!(!(abs(temp_1222) <= intBitsToFloat(0x7F800000))))
            {
                temp_1233 = intBitsToFloat(floatBitsToInt(temp_1222) & 0x80000000 | temp_1232);
            }
            temp_1234 = temp_1233;
            temp_1235 = (temp_1234 + 5.0) * (1.0 / temp_1213);
            temp_1217 = temp_1208 * temp_1235;
            temp_1218 = temp_1209 * temp_1235;
            temp_1219 = temp_1211 * temp_1235;
        }
        temp_1236 = temp_1217;
        temp_1237 = temp_1218;
        temp_1238 = temp_1219;
        temp_1239 = temp_1221;
        temp_1186 = temp_1236;
        temp_1187 = temp_1237;
        temp_1188 = temp_1238;
        temp_1189 = temp_1239;
    }
    temp_1240 = temp_1186;
    temp_1241 = temp_1187;
    temp_1242 = temp_1188;
    temp_1243 = temp_1189;
    temp_1244 = fma(fp_c4.data[4].z, fp_c3.data[2].z, fma(fp_c4.data[4].x, fp_c3.data[2].x, fp_c4.data[4].y * fp_c3.data[2].y)) + fp_c3.data[2].w + fma(in_attr3.z, fp_c3.data[2].z, fma(in_attr3.x, fp_c3.data[2].x, in_attr3.y * fp_c3.data[2].y));
    temp_1245 = clamp(0.0 + temp_1168, 0.0, 1.0) * fp_c6.data[96].y;
    temp_1246 = clamp(0.0 + temp_1169, 0.0, 1.0) * fp_c6.data[96].x;
    temp_1247 = exp2(log2(abs(((-(temp_1163)) + log2(min(max((-(temp_1244)), fp_c6.data[95].x), fp_c6.data[95].y))) * 0.693147182 * temp_1167)) * temp_1165) * fp_c6.data[96].z;
    temp_1248 = texture(fp_t_tcb_14, vec3(temp_1246, temp_1245, temp_1247)).xyz;
    temp_1249 = temp_1248.y;
    temp_1250 = texture(fp_t_tcb_12, vec3(temp_1246, temp_1245, temp_1247)).xyz;
    temp_1251 = texture(fp_t_tcb_1C, vec2(temp_1169, temp_1168)).xyzw;
    temp_1252 = temp_1251.w;
    temp_1253 = temp_789 * temp_778 * fp_c7.data[2].y;
    temp_1254 = temp_19 != 0.0;
    temp_1255 = fma(temp_790, (-(temp_1173)) + clamp(fma(temp_796, fma(temp_796, 0.193900004, fma(temp_1172, 1.40400004, -0.522800028)), fma(temp_1172, fma(temp_1172, fma(temp_1172, 2.66100001, -3.60299993), 1.699), 0.604499996)), 0.0, 1.0), temp_791 * temp_1173) * (exp2(log2(abs(temp_1171.w)) * fp_c3.data[64].y) * fp_c3.data[64].x);
    temp_1256 = fma(fma(temp_184, temp_146 * fp_c5.data[8].y, temp_206), fp_c5.data[26].z, fma(temp_1178, temp_1171.y * temp_1255 * temp_1253, temp_1160));
    temp_1257 = clamp(temp_1244 * (-(1.0 / fp_c6.data[95].x)), 0.0, 1.0);
    temp_1258 = fma(fma(temp_184, temp_185, temp_206), fp_c5.data[26].z, fma(temp_1178, temp_1171.x * temp_1255 * temp_1253, temp_1162));
    temp_1259 = fma(fma(temp_184, temp_145.z * fp_c5.data[8].z, temp_206), fp_c5.data[26].z, fma(temp_1178, temp_1171.z * temp_1255 * temp_1253, temp_1161));
    temp_1260 = (-(temp_1259)) + temp_1242;
    temp_1261 = fma((-(temp_1256)) + temp_1240, temp_1243, temp_1256);
    temp_1262 = fma((-(temp_1258)) + temp_1241, temp_1243, temp_1258);
    temp_1263 = fma(temp_1260, temp_1243, temp_1259);
    temp_1264 = temp_1249;
    temp_1265 = temp_1260;
    if (!temp_1254)
    {
        temp_1264 = temp_1261 * 0.586610973;
    }
    temp_1266 = temp_1264;
    temp_1267 = temp_1266;
    if (!temp_1254)
    {
        temp_1267 = fma(temp_1262, 0.298911989, temp_1266);
    }
    temp_1268 = temp_1267;
    temp_1269 = temp_1268;
    if (!temp_1254)
    {
        temp_1265 = fma(temp_1263, 0.114478, temp_1268);
    }
    temp_1270 = temp_1265;
    if (temp_1254)
    {
        temp_1269 = 1.0;
    }
    temp_1271 = temp_1269;
    temp_1272 = temp_1271;
    if (!temp_1254)
    {
        temp_1272 = (-(clamp(temp_1270 * 0.100000001, 0.0, 1.0))) + 1.0;
    }
    temp_1273 = temp_1272;
    out_attr0.x = fma(fma((-(temp_1262)) + fma(temp_1262, exp2((-(temp_1248.x * temp_1257))), temp_1250.x * temp_1257), temp_1273, temp_1262), temp_1252, temp_1251.x);
    out_attr0.y = fma(fma((-(temp_1261)) + fma(temp_1261, exp2((-(temp_1249 * temp_1257))), temp_1250.y * temp_1257), temp_1273, temp_1261), temp_1252, temp_1251.y);
    out_attr0.z = fma(fma((-(temp_1263)) + fma(temp_1263, exp2((-(temp_1248.z * temp_1257))), temp_1250.z * temp_1257), temp_1273, temp_1263), temp_1252, temp_1251.z);
    out_attr0.w = fp_c5.data[26].w * fp_c4.data[6].x;
    return;
}
