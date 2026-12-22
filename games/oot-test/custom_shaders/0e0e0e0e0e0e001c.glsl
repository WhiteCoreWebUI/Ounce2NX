// Replacement for Zelda's pixel shader c641aac8a248e9dc, one of the Model shaders with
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

layout (binding = 0) uniform sampler2D fp_t_tcb_3A;
layout (binding = 1) uniform sampler2D fp_t_tcb_A;
layout (binding = 2) uniform sampler2D fp_t_tcb_20;
layout (binding = 3) uniform sampler2DArray fp_t_tcb_2A;
layout (binding = 4) uniform sampler2D fp_t_tcb_38;
layout (binding = 5) uniform sampler2D fp_t_tcb_C;
layout (binding = 6) uniform sampler2D fp_t_tcb_28;
layout (binding = 7) uniform sampler2D fp_t_tcb_8;
layout (binding = 8) uniform sampler2DArrayShadow fp_t_tcb_2E;
layout (binding = 9) uniform sampler2D fp_t_tcb_32;
layout (binding = 10) uniform sampler2D fp_t_tcb_30;
layout (binding = 11) uniform samplerCube fp_t_tcb_34;
layout (binding = 12) uniform sampler3D fp_t_tcb_26;
layout (binding = 13) uniform sampler2D fp_t_tcb_36;
layout (binding = 14) uniform sampler3D fp_t_tcb_24;
layout (binding = 15) uniform sampler3D fp_t_tcb_22;
layout (location = 2) in vec4 in_attr2;
layout (location = 3) in vec4 in_attr3;
layout (location = 4) in vec4 in_attr4;
layout (location = 5) in vec4 in_attr5;
layout (location = 6) in vec4 in_attr6;
layout (location = 14) in vec4 in_attr14;
layout (location = 15) in vec4 in_attr15;
layout (location = 16) in vec4 in_attr16;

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
    precise vec3 temp_7;
    precise float temp_8;
    precise float temp_9;
    precise float temp_10;
    precise float temp_11;
    precise vec2 temp_12;
    precise vec4 temp_13;
    precise float temp_14;
    precise float temp_15;
    precise float temp_16;
    precise float temp_17;
    precise float temp_18;
    precise vec2 temp_19;
    precise vec4 temp_20;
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
    precise float temp_68;
    precise float temp_69;
    precise float temp_70;
    precise float temp_71;
    precise float temp_72;
    precise float temp_73;
    precise float temp_74;
    precise float temp_75;
    precise float temp_76;
    precise float temp_77;
    precise float temp_78;
    precise float temp_79;
    precise float temp_80;
    bool temp_81;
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
    bool temp_107;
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
    int temp_119;
    precise float temp_120;
    precise float temp_121;
    precise float temp_122;
    precise float temp_123;
    precise float temp_124;
    precise float temp_125;
    precise float temp_126;
    precise float temp_127;
    int temp_128;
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
    precise float temp_141;
    precise float temp_142;
    precise float temp_143;
    precise float temp_144;
    precise float temp_145;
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
    bool temp_162;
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
    int temp_181;
    precise float temp_182;
    precise float temp_183;
    precise float temp_184;
    precise float temp_185;
    precise float temp_186;
    bool temp_187;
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
    bool temp_200;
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
    precise float temp_223;
    int temp_224;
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
    precise float temp_243;
    precise float temp_244;
    precise float temp_245;
    precise float temp_246;
    precise float temp_247;
    precise float temp_248;
    precise float temp_249;
    precise float temp_250;
    precise float temp_251;
    precise float temp_252;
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
    precise float temp_264;
    precise float temp_265;
    precise float temp_266;
    precise float temp_267;
    precise float temp_268;
    precise float temp_269;
    precise float temp_270;
    precise float temp_271;
    precise float temp_272;
    int temp_273;
    int temp_274;
    int temp_275;
    int temp_276;
    int temp_277;
    precise float temp_278;
    int temp_279;
    int temp_280;
    int temp_281;
    precise float temp_282;
    precise float temp_283;
    bool temp_284;
    bool temp_285;
    precise float temp_286;
    precise float temp_287;
    precise float temp_288;
    precise float temp_289;
    precise float temp_290;
    precise float temp_291;
    precise float temp_292;
    precise float temp_293;
    int temp_294;
    int temp_295;
    precise float temp_296;
    int temp_297;
    int temp_298;
    precise float temp_299;
    precise float temp_300;
    precise float temp_301;
    int temp_302;
    precise float temp_303;
    int temp_304;
    int temp_305;
    bool temp_306;
    bool temp_307;
    bool temp_308;
    bool temp_309;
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
    precise float temp_328;
    precise float temp_329;
    precise float temp_330;
    precise float temp_331;
    precise float temp_332;
    precise float temp_333;
    precise float temp_334;
    precise float temp_335;
    bool temp_336;
    int temp_337;
    precise float temp_338;
    precise float temp_339;
    precise float temp_340;
    precise float temp_341;
    int temp_342;
    precise float temp_343;
    int temp_344;
    precise float temp_345;
    int temp_346;
    int temp_347;
    bool temp_348;
    bool temp_349;
    bool temp_350;
    bool temp_351;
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
    int temp_369;
    precise float temp_370;
    precise float temp_371;
    precise float temp_372;
    bool temp_373;
    bool temp_374;
    precise float temp_375;
    precise float temp_376;
    precise float temp_377;
    bool temp_378;
    precise float temp_379;
    precise float temp_380;
    precise float temp_381;
    int temp_382;
    bool temp_383;
    bool temp_384;
    bool temp_385;
    precise float temp_386;
    precise float temp_387;
    precise float temp_388;
    precise float temp_389;
    precise float temp_390;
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
    bool temp_409;
    precise float temp_410;
    int temp_411;
    int temp_412;
    int temp_413;
    int temp_414;
    bool temp_415;
    int temp_416;
    precise float temp_417;
    bool temp_418;
    precise float temp_419;
    int temp_420;
    int temp_421;
    int temp_422;
    int temp_423;
    bool temp_424;
    int temp_425;
    precise float temp_426;
    precise float temp_427;
    precise float temp_428;
    precise float temp_429;
    precise float temp_430;
    int temp_431;
    int temp_432;
    int temp_433;
    precise float temp_434;
    bool temp_435;
    precise float temp_436;
    precise float temp_437;
    int temp_438;
    int temp_439;
    int temp_440;
    precise float temp_441;
    int temp_442;
    int temp_443;
    precise float temp_444;
    precise float temp_445;
    precise float temp_446;
    precise float temp_447;
    int temp_448;
    int temp_449;
    int temp_450;
    int temp_451;
    int temp_452;
    int temp_453;
    int temp_454;
    int temp_455;
    int temp_456;
    bool temp_457;
    int temp_458;
    int temp_459;
    precise float temp_460;
    int temp_461;
    int temp_462;
    precise float temp_463;
    precise float temp_464;
    int temp_465;
    precise float temp_466;
    int temp_467;
    int temp_468;
    precise float temp_469;
    int temp_470;
    int temp_471;
    precise float temp_472;
    precise float temp_473;
    precise float temp_474;
    int temp_475;
    int temp_476;
    bool temp_477;
    precise float temp_478;
    int temp_479;
    int temp_480;
    precise float temp_481;
    int temp_482;
    int temp_483;
    precise float temp_484;
    int temp_485;
    int temp_486;
    precise float temp_487;
    precise float temp_488;
    int temp_489;
    precise float temp_490;
    precise float temp_491;
    int temp_492;
    int temp_493;
    int temp_494;
    int temp_495;
    int temp_496;
    int temp_497;
    bool temp_498;
    int temp_499;
    int temp_500;
    precise float temp_501;
    int temp_502;
    int temp_503;
    precise float temp_504;
    precise float temp_505;
    int temp_506;
    precise float temp_507;
    int temp_508;
    int temp_509;
    int temp_510;
    int temp_511;
    int temp_512;
    precise float temp_513;
    precise float temp_514;
    precise float temp_515;
    precise float temp_516;
    precise float temp_517;
    precise float temp_518;
    precise float temp_519;
    int temp_520;
    int temp_521;
    int temp_522;
    int temp_523;
    int temp_524;
    int temp_525;
    int temp_526;
    int temp_527;
    precise float temp_528;
    precise float temp_529;
    precise float temp_530;
    precise float temp_531;
    precise float temp_532;
    bool temp_533;
    bool temp_534;
    bool temp_535;
    bool temp_536;
    precise float temp_537;
    precise float temp_538;
    int temp_539;
    int temp_540;
    int temp_541;
    bool temp_542;
    int temp_543;
    int temp_544;
    int temp_545;
    bool temp_546;
    bool temp_547;
    uint temp_548;
    precise float temp_549;
    uint temp_550;
    precise float temp_551;
    bool temp_552;
    bool temp_553;
    precise float temp_554;
    bool temp_555;
    precise float temp_556;
    precise float temp_557;
    precise float temp_558;
    precise float temp_559;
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
    int temp_571;
    int temp_572;
    int temp_573;
    int temp_574;
    int temp_575;
    int temp_576;
    bool temp_577;
    bool temp_578;
    precise float temp_579;
    bool temp_580;
    bool temp_581;
    bool temp_582;
    precise float temp_583;
    precise float temp_584;
    uint temp_585;
    precise float temp_586;
    bool temp_587;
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
    bool temp_610;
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
    precise float temp_630;
    precise float temp_631;
    precise float temp_632;
    precise float temp_633;
    precise float temp_634;
    precise float temp_635;
    precise float temp_636;
    precise float temp_637;
    precise float temp_638;
    int temp_639;
    int temp_640;
    int temp_641;
    int temp_642;
    int temp_643;
    int temp_644;
    precise float temp_645;
    int temp_646;
    int temp_647;
    precise float temp_648;
    precise float temp_649;
    int temp_650;
    int temp_651;
    int temp_652;
    int temp_653;
    int temp_654;
    int temp_655;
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
    bool temp_671;
    bool temp_672;
    precise float temp_673;
    uint temp_674;
    precise float temp_675;
    bool temp_676;
    bool temp_677;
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
    precise float temp_696;
    precise float temp_697;
    precise float temp_698;
    bool temp_699;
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
    bool temp_725;
    int temp_726;
    int temp_727;
    int temp_728;
    int temp_729;
    int temp_730;
    int temp_731;
    bool temp_732;
    int temp_733;
    int temp_734;
    precise float temp_735;
    int temp_736;
    int temp_737;
    int temp_738;
    int temp_739;
    int temp_740;
    int temp_741;
    bool temp_742;
    int temp_743;
    int temp_744;
    precise float temp_745;
    int temp_746;
    int temp_747;
    precise float temp_748;
    precise float temp_749;
    bool temp_750;
    int temp_751;
    int temp_752;
    precise float temp_753;
    int temp_754;
    int temp_755;
    int temp_756;
    int temp_757;
    int temp_758;
    int temp_759;
    bool temp_760;
    int temp_761;
    int temp_762;
    precise float temp_763;
    int temp_764;
    int temp_765;
    precise float temp_766;
    precise float temp_767;
    int temp_768;
    precise float temp_769;
    int temp_770;
    int temp_771;
    bool temp_772;
    precise float temp_773;
    precise float temp_774;
    int temp_775;
    int temp_776;
    precise float temp_777;
    precise float temp_778;
    int temp_779;
    int temp_780;
    precise float temp_781;
    precise float temp_782;
    precise float temp_783;
    precise float temp_784;
    int temp_785;
    precise float temp_786;
    precise float temp_787;
    precise float temp_788;
    precise float temp_789;
    precise float temp_790;
    precise float temp_791;
    precise float temp_792;
    int temp_793;
    int temp_794;
    int temp_795;
    precise float temp_796;
    precise float temp_797;
    precise float temp_798;
    precise float temp_799;
    precise float temp_800;
    precise float temp_801;
    precise float temp_802;
    precise float temp_803;
    precise float temp_804;
    precise float temp_805;
    int temp_806;
    int temp_807;
    int temp_808;
    int temp_809;
    int temp_810;
    precise float temp_811;
    precise float temp_812;
    precise float temp_813;
    precise float temp_814;
    precise float temp_815;
    precise float temp_816;
    precise float temp_817;
    precise float temp_818;
    precise float temp_819;
    int temp_820;
    int temp_821;
    int temp_822;
    int temp_823;
    int temp_824;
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
    precise float temp_836;
    precise float temp_837;
    precise float temp_838;
    precise float temp_839;
    precise float temp_840;
    precise float temp_841;
    precise float temp_842;
    precise float temp_843;
    precise float temp_844;
    precise float temp_845;
    precise float temp_846;
    int temp_847;
    int temp_848;
    int temp_849;
    int temp_850;
    int temp_851;
    precise float temp_852;
    precise float temp_853;
    precise float temp_854;
    precise float temp_855;
    precise float temp_856;
    precise float temp_857;
    precise float temp_858;
    precise float temp_859;
    precise float temp_860;
    int temp_861;
    int temp_862;
    int temp_863;
    int temp_864;
    int temp_865;
    precise float temp_866;
    precise float temp_867;
    precise float temp_868;
    int temp_869;
    int temp_870;
    precise float temp_871;
    precise float temp_872;
    precise float temp_873;
    precise float temp_874;
    precise float temp_875;
    precise float temp_876;
    int temp_877;
    int temp_878;
    precise float temp_879;
    int temp_880;
    precise float temp_881;
    precise float temp_882;
    precise float temp_883;
    precise float temp_884;
    precise float temp_885;
    precise float temp_886;
    precise float temp_887;
    precise float temp_888;
    precise float temp_889;
    int temp_890;
    bool temp_891;
    precise float temp_892;
    precise float temp_893;
    precise float temp_894;
    precise float temp_895;
    precise float temp_896;
    precise float temp_897;
    precise float temp_898;
    int temp_899;
    precise float temp_900;
    precise float temp_901;
    precise float temp_902;
    precise float temp_903;
    precise float temp_904;
    int temp_905;
    int temp_906;
    precise float temp_907;
    precise float temp_908;
    precise float temp_909;
    precise float temp_910;
    precise float temp_911;
    precise float temp_912;
    int temp_913;
    precise float temp_914;
    precise float temp_915;
    precise float temp_916;
    precise float temp_917;
    precise float temp_918;
    precise float temp_919;
    precise float temp_920;
    precise float temp_921;
    precise float temp_922;
    int temp_923;
    int temp_924;
    int temp_925;
    int temp_926;
    int temp_927;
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
    int temp_940;
    int temp_941;
    int temp_942;
    int temp_943;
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
    int temp_961;
    precise float temp_962;
    precise float temp_963;
    precise float temp_964;
    precise float temp_965;
    precise float temp_966;
    precise float temp_967;
    int temp_968;
    int temp_969;
    int temp_970;
    int temp_971;
    int temp_972;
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
    int temp_1007;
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
    bool temp_1021;
    precise float temp_1022;
    precise float temp_1023;
    precise float temp_1024;
    precise float temp_1025;
    precise float temp_1026;
    precise float temp_1027;
    precise float temp_1028;
    bool temp_1029;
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
    bool temp_1049;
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
    uint temp_1103;
    precise float temp_1104;
    bool temp_1105;
    bool temp_1106;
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
    precise float temp_1120;
    precise float temp_1121;
    precise float temp_1122;
    precise float temp_1123;
    precise float temp_1124;
    precise float temp_1125;
    precise float temp_1126;
    precise float temp_1127;
    precise float temp_1128;
    precise float temp_1129;
    precise float temp_1130;
    precise float temp_1131;
    precise float temp_1132;
    precise float temp_1133;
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
    precise float temp_1145;
    precise float temp_1146;
    precise float temp_1147;
    precise float temp_1148;
    precise float temp_1149;
    precise float temp_1150;
    precise float temp_1151;
    precise float temp_1152;
    bool temp_1153;
    int temp_1154;
    precise float temp_1155;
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
    precise float temp_1170;
    precise float temp_1171;
    precise float temp_1172;
    precise float temp_1173;
    precise float temp_1174;
    precise float temp_1175;
    precise float temp_1176;
    precise float temp_1177;
    int temp_1178;
    int temp_1179;
    int temp_1180;
    int temp_1181;
    int temp_1182;
    int temp_1183;
    precise float temp_1184;
    int temp_1185;
    precise float temp_1186;
    precise float temp_1187;
    precise float temp_1188;
    precise float temp_1189;
    precise float temp_1190;
    int temp_1191;
    int temp_1192;
    precise float temp_1193;
    precise float temp_1194;
    precise float temp_1195;
    precise float temp_1196;
    precise float temp_1197;
    precise float temp_1198;
    int temp_1199;
    precise float temp_1200;
    precise float temp_1201;
    precise float temp_1202;
    precise float temp_1203;
    precise float temp_1204;
    precise float temp_1205;
    precise float temp_1206;
    precise float temp_1207;
    precise float temp_1208;
    int temp_1209;
    int temp_1210;
    int temp_1211;
    int temp_1212;
    int temp_1213;
    precise float temp_1214;
    precise float temp_1215;
    precise float temp_1216;
    int temp_1217;
    int temp_1218;
    precise float temp_1219;
    int temp_1220;
    precise float temp_1221;
    precise float temp_1222;
    precise float temp_1223;
    precise float temp_1224;
    precise float temp_1225;
    precise float temp_1226;
    int temp_1227;
    int temp_1228;
    int temp_1229;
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
    precise float temp_1246;
    precise float temp_1247;
    precise float temp_1248;
    int temp_1249;
    int temp_1250;
    int temp_1251;
    precise float temp_1252;
    precise float temp_1253;
    precise float temp_1254;
    precise float temp_1255;
    precise float temp_1256;
    precise float temp_1257;
    precise float temp_1258;
    precise float temp_1259;
    precise float temp_1260;
    int temp_1261;
    bool temp_1262;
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
    precise float temp_1274;
    precise float temp_1275;
    precise float temp_1276;
    precise float temp_1277;
    precise float temp_1278;
    precise float temp_1279;
    precise float temp_1280;
    precise float temp_1281;
    precise float temp_1282;
    precise float temp_1283;
    precise float temp_1284;
    precise vec4 temp_1285;
    precise vec4 temp_1286;
    precise float temp_1287;
    precise float temp_1288;
    precise float temp_1289;
    precise float temp_1290;
    precise float temp_1291;
    precise float temp_1292;
    precise float temp_1293;
    precise float temp_1294;
    precise float temp_1295;
    precise float temp_1296;
    precise float temp_1297;
    precise float temp_1298;
    precise float temp_1299;
    precise float temp_1300;
    precise float temp_1301;
    precise float temp_1302;
    precise float temp_1303;
    precise float temp_1304;
    precise float temp_1305;
    precise float temp_1306;
    precise float temp_1307;
    precise float temp_1308;
    precise float temp_1309;
    precise float temp_1310;
    precise float temp_1311;
    precise float temp_1312;
    precise float temp_1313;
    precise float temp_1314;
    precise float temp_1315;
    precise float temp_1316;
    precise float temp_1317;
    precise float temp_1318;
    precise float temp_1319;
    precise float temp_1320;
    precise float temp_1321;
    precise float temp_1322;
    precise float temp_1323;
    precise float temp_1324;
    precise float temp_1325;
    precise float temp_1326;
    precise float temp_1327;
    precise float temp_1328;
    precise float temp_1329;
    precise float temp_1330;
    precise float temp_1331;
    precise float temp_1332;
    precise float temp_1333;
    precise float temp_1334;
    precise float temp_1335;
    precise float temp_1336;
    precise float temp_1337;
    precise float temp_1338;
    precise float temp_1339;
    precise float temp_1340;
    precise float temp_1341;
    precise float temp_1342;
    precise float temp_1343;
    precise float temp_1344;
    precise float temp_1345;
    precise float temp_1346;
    precise float temp_1347;
    precise float temp_1348;
    precise vec3 temp_1349;
    precise float temp_1350;
    precise float temp_1351;
    precise float temp_1352;
    precise float temp_1353;
    precise float temp_1354;
    precise float temp_1355;
    precise float temp_1356;
    precise float temp_1357;
    precise float temp_1358;
    precise float temp_1359;
    precise float temp_1360;
    precise float temp_1361;
    precise float temp_1362;
    precise float temp_1363;
    precise vec3 temp_1364;
    precise float temp_1365;
    precise float temp_1366;
    precise float temp_1367;
    precise float temp_1368;
    precise float temp_1369;
    precise float temp_1370;
    precise float temp_1371;
    precise float temp_1372;
    precise float temp_1373;
    precise float temp_1374;
    precise float temp_1375;
    precise float temp_1376;
    precise float temp_1377;
    precise float temp_1378;
    precise float temp_1379;
    precise float temp_1380;
    precise float temp_1381;
    bool temp_1382;
    precise float temp_1383;
    precise float temp_1384;
    precise float temp_1385;
    precise float temp_1386;
    precise float temp_1387;
    precise float temp_1388;
    precise float temp_1389;
    precise float temp_1390;
    precise float temp_1391;
    precise float temp_1392;
    precise float temp_1393;
    bool temp_1394;
    precise float temp_1395;
    precise float temp_1396;
    precise float temp_1397;
    precise float temp_1398;
    precise float temp_1399;
    precise float temp_1400;
    precise float temp_1401;
    int temp_1402;
    int temp_1403;
    precise float temp_1404;
    precise float temp_1405;
    precise float temp_1406;
    precise float temp_1407;
    precise float temp_1408;
    precise float temp_1409;
    precise float temp_1410;
    precise float temp_1411;
    precise float temp_1412;
    precise float temp_1413;
    precise float temp_1414;
    precise float temp_1415;
    precise float temp_1416;
    precise float temp_1417;
    precise float temp_1418;
    precise float temp_1419;
    precise float temp_1420;
    precise float temp_1421;
    precise float temp_1422;
    precise float temp_1423;
    precise float temp_1424;
    precise float temp_1425;
    precise float temp_1426;
    precise vec3 temp_1427;
    precise vec3 temp_1428;
    precise float temp_1429;
    precise float temp_1430;
    precise float temp_1431;
    precise float temp_1432;
    precise float temp_1433;
    precise vec3 temp_1434;
    precise float temp_1435;
    precise vec3 temp_1436;
    precise vec3 temp_1437;
    precise vec3 temp_1438;
    precise float temp_1439;
    precise float temp_1440;
    precise float temp_1441;
    temp_1262 = false;
    temp_1106 = false;
    temp_1105 = false;
    temp_772 = false;
    temp_671 = false;
    temp_656 = false;
    temp_677 = false;
    temp_676 = false;
    temp_588 = false;
    temp_587 = false;
    temp_0 = in_attr3.y;
    temp_1 = in_attr3.x;
    temp_2 = in_attr3.z;
    temp_3 = in_attr6.x;
    temp_4 = in_attr6.y;
    temp_5 = gl_FragCoord.x * fp_c3.data[18].z;
    temp_6 = gl_FragCoord.y * fp_c3.data[18].w;
    temp_7 = textureGather(fp_t_tcb_3A, vec2(fma(0.25, fp_c3.data[18].z, temp_5), fma(0.25, fp_c3.data[18].w, temp_6)), 0).xzw;
    temp_8 = temp_0 + fp_c4.data[4].y;
    temp_9 = temp_1 + fp_c4.data[4].x;
    temp_10 = temp_2 + fp_c4.data[4].z;
    temp_11 = 1.0 / (fma(temp_10, fp_c3.data[0x31A].z, fma(temp_9, fp_c3.data[0x31A].x, temp_8 * fp_c3.data[0x31A].y)) + fp_c3.data[0x31A].w);
    temp_12 = texture(fp_t_tcb_A, vec2(temp_3, temp_4)).xy;
    temp_13 = texture(fp_t_tcb_20, vec2(temp_5, temp_6)).xyzw;
    temp_14 = temp_13.x;
    temp_15 = temp_13.y;
    temp_16 = temp_13.w;
    temp_17 = texture(fp_t_tcb_38, vec2((fma(temp_10, fp_c3.data[0x317].z, fma(temp_9, fp_c3.data[0x317].x, temp_8 * fp_c3.data[0x317].y)) + fp_c3.data[0x317].w) * temp_11, (fma(temp_10, fp_c3.data[0x318].z, fma(temp_9, fp_c3.data[0x318].x, temp_8 * fp_c3.data[0x318].y)) + fp_c3.data[0x318].w) * temp_11)).x;
    temp_18 = texture(fp_t_tcb_C, vec2(temp_3, temp_4)).z;
    temp_19 = texture(fp_t_tcb_28, vec2(temp_5, temp_6)).yz;
    temp_20 = texture(fp_t_tcb_8, vec2(temp_3, temp_4)).xyzw;
    temp_21 = temp_20.x;
    temp_22 = temp_20.y;
    temp_23 = temp_20.z;
    temp_24 = fma(fp_c3.data[7].z, 0.5, temp_5 + -0.5);
    temp_25 = fma(fp_c3.data[8].z, -0.5, temp_6 + -0.5);
    temp_26 = fp_c3.data[17].x * -2.0;
    temp_27 = fp_c3.data[17].y * 2.0;
    temp_28 = temp_26 * temp_24;
    temp_29 = temp_27 * temp_25;
    temp_30 = in_attr2.x;
    temp_31 = in_attr2.z;
    temp_32 = in_attr14.x;
    temp_33 = in_attr14.w;
    temp_34 = in_attr16.y;
    temp_35 = in_attr15.z;
    temp_36 = in_attr14.z;
    temp_37 = in_attr15.y;
    temp_38 = in_attr15.x;
    temp_39 = in_attr16.w;
    temp_40 = in_attr16.z;
    temp_41 = in_attr15.w;
    temp_42 = in_attr16.x;
    temp_43 = fma(temp_7.z, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_44 = fma(temp_7.y, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_45 = fma(temp_7.x, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_46 = temp_28 * (-(temp_43));
    temp_47 = temp_29 * (-(temp_43));
    temp_48 = fma(temp_26 * (temp_24 + fp_c3.data[18].z), (-(temp_44)), (-(temp_46)));
    temp_49 = fma(temp_29, (-(temp_44)), (-(temp_47)));
    temp_50 = temp_43 + (-(temp_44));
    temp_51 = temp_43 + (-(temp_45));
    temp_52 = fma(temp_27 * (temp_25 + fp_c3.data[18].w), (-(temp_45)), (-(temp_47)));
    temp_53 = fma(temp_28, (-(temp_45)), (-(temp_46)));
    temp_54 = fma(temp_50, temp_52, (-(temp_49 * temp_51)));
    temp_55 = fma(temp_49, temp_53, (-(temp_48 * temp_52)));
    temp_56 = fma(temp_48, temp_51, (-(temp_50 * temp_53)));
    temp_57 = in_attr5.z;
    temp_58 = fma(fp_c4.data[4].z, fp_c3.data[1].z, fma(fp_c4.data[4].x, fp_c3.data[1].x, fp_c4.data[4].y * fp_c3.data[1].y)) + fp_c3.data[1].w + fma(temp_2, fp_c3.data[1].z, fma(temp_1, fp_c3.data[1].x, temp_0 * fp_c3.data[1].y));
    temp_59 = in_attr2.y;
    temp_60 = in_attr5.x;
    temp_61 = in_attr5.y;
    temp_62 = fma(fp_c4.data[4].z, fp_c3.data[2].z, fma(fp_c4.data[4].x, fp_c3.data[2].x, fp_c4.data[4].y * fp_c3.data[2].y)) + fp_c3.data[2].w + fma(temp_2, fp_c3.data[2].z, fma(temp_1, fp_c3.data[2].x, temp_0 * fp_c3.data[2].y));
    temp_63 = fma(fp_c4.data[4].z, fp_c3.data[0].z, fma(fp_c4.data[4].x, fp_c3.data[0].x, fp_c4.data[4].y * fp_c3.data[0].y)) + fp_c3.data[0].w + fma(temp_2, fp_c3.data[0].z, fma(temp_1, fp_c3.data[0].x, temp_0 * fp_c3.data[0].y));
    temp_64 = inversesqrt(fma(temp_55, temp_55, fma(temp_54, temp_54, temp_56 * temp_56)));
    temp_65 = temp_54 * temp_64;
    temp_66 = fma(min(max(fma(temp_12.x, 4.0, -2.0), -1.0), 1.0), 1.00393701, -0.003937006);
    temp_67 = fma(min(max(fma(temp_12.y, 4.0, -2.0), -1.0), 1.0), 1.00393701, -0.003937006);
    temp_68 = in_attr4.x * temp_67;
    temp_69 = temp_56 * temp_64;
    temp_70 = temp_55 * temp_64;
    temp_71 = in_attr14.y;
    temp_72 = sqrt(clamp((-(fma(temp_66, temp_66, temp_67 * temp_67))) + 1.0, 0.0, 1.0));
    temp_73 = temp_32 * 0.282094985;
    temp_74 = fma(temp_59, temp_72, fma(temp_61, temp_66, fma(temp_31, temp_60, (-(temp_30 * temp_57))) * temp_68));
    temp_75 = fma(temp_30, temp_72, fma(temp_60, temp_66, fma(temp_59, temp_57, (-(temp_31 * temp_61))) * temp_68));
    temp_76 = fma(temp_31, temp_72, fma(temp_57, temp_66, fma(temp_30, temp_61, (-(temp_59 * temp_60))) * temp_68));
    temp_77 = temp_71 * 0.282094985;
    temp_78 = temp_36 * 0.282094985;
    temp_79 = inversesqrt(fma(temp_76, temp_76, fma(temp_75, temp_75, temp_74 * temp_74)));
    temp_80 = (temp_36 + (temp_32 + temp_71)) * 0.282094806;
    temp_81 = temp_80 > 0.0;
    temp_82 = temp_74 * temp_79;
    temp_83 = temp_76 * temp_79;
    temp_84 = max(sqrt(fma(temp_35, temp_35, fma(temp_34, temp_34, temp_33 * temp_33))), 9.99999975E-06);
    temp_85 = temp_75 * temp_79;
    temp_86 = temp_84 * 0.162867993;
    temp_87 = fma(temp_83, fp_c3.data[12].z, fma(temp_85, fp_c3.data[12].x, temp_82 * fp_c3.data[12].y));
    temp_88 = max(sqrt(fma(temp_42, temp_42, fma(temp_39, temp_39, temp_37 * temp_37))), 9.99999975E-06);
    temp_89 = fma(temp_83, fp_c3.data[11].z, fma(temp_85, fp_c3.data[11].x, temp_82 * fp_c3.data[11].y));
    temp_90 = max(sqrt(fma(temp_41, temp_41, fma(temp_40, temp_40, temp_38 * temp_38))), 9.99999975E-06);
    temp_91 = temp_88 * 0.162867993;
    temp_92 = temp_90 * 0.162867993;
    temp_93 = fma(temp_83, fp_c3.data[13].z, fma(temp_85, fp_c3.data[13].x, temp_82 * fp_c3.data[13].y));
    temp_94 = min((-(temp_62)), temp_15);
    temp_95 = fma(clamp(temp_86 * (1.0 / max(temp_73, 9.99999975E-06)), 0.0, 1.0), 2.0, 1.0);
    temp_96 = fma(temp_70, fp_c3.data[12].z, fma(temp_65, fp_c3.data[12].x, temp_69 * fp_c3.data[12].y)) + (-(temp_87));
    temp_97 = temp_73 + temp_86;
    temp_98 = fma(temp_96, fp_c6.data[67].w, temp_87);
    temp_99 = temp_77 + temp_92;
    temp_100 = fma(temp_70, fp_c3.data[11].z, fma(temp_65, fp_c3.data[11].x, temp_69 * fp_c3.data[11].y)) + (-(temp_89));
    temp_101 = temp_78 + temp_91;
    temp_102 = temp_94 > max(temp_14, fp_c3.data[14].x) ? (-(temp_8)) + (temp_13.z + fp_c3.data[12].w) : 0.0;
    temp_103 = fma(temp_70, fp_c3.data[13].z, fma(temp_65, fp_c3.data[13].x, temp_69 * fp_c3.data[13].y)) + (-(temp_93));
    temp_104 = fma(temp_100, fp_c6.data[67].w, temp_89);
    temp_105 = fma(temp_103, fp_c6.data[67].w, temp_93);
    temp_106 = temp_104 * fp_c6.data[23].x;
    temp_107 = temp_102 > 0.0;
    temp_108 = clamp(temp_92 * (1.0 / max(temp_77, 9.99999975E-06)), 0.0, 1.0);
    temp_109 = clamp(temp_91 * (1.0 / max(temp_78, 9.99999975E-06)), 0.0, 1.0);
    temp_110 = 1.0 / temp_99;
    temp_111 = clamp(fma((-(temp_105)), fp_c6.data[23].z, fma((-(temp_98)), fp_c6.data[23].y, (-(temp_106)))), 0.0, 1.0);
    temp_112 = temp_95;
    temp_113 = temp_108;
    temp_114 = temp_109;
    temp_115 = temp_106;
    temp_116 = temp_111;
    temp_117 = temp_16;
    temp_118 = temp_94;
    temp_119 = floatBitsToInt(temp_91);
    temp_120 = temp_15;
    if (!temp_107)
    {
        temp_112 = fp_c6.data[5].x;
        temp_113 = fp_c6.data[5].y;
        temp_114 = fp_c6.data[5].z;
    }
    temp_121 = temp_112;
    temp_122 = temp_113;
    temp_123 = temp_114;
    temp_124 = temp_110;
    temp_125 = temp_121;
    temp_126 = temp_122;
    temp_127 = temp_123;
    if (!(!temp_107))
    {
        temp_128 = int(trunc(min(max(0.0, temp_16), 4.5999999))) << 5;
        temp_129 = fp_c6.data[(int(uint(temp_128) >> 4)) + 45].z;
        temp_130 = temp_102 * (1.0 / (-(fp_c6.data[23].y))) * fp_c6.data[(int(uint(temp_128) >> 4)) + 46].x;
        temp_131 = exp2(temp_130 * (-(fp_c6.data[(int(uint(temp_128) >> 4)) + 45].x)));
        temp_132 = exp2(temp_130 * (-(fp_c6.data[(int(uint(temp_128) >> 4)) + 45].y)));
        temp_133 = exp2(temp_130 * (-(temp_129)));
        temp_124 = temp_129;
        temp_115 = temp_131;
        temp_116 = temp_132;
        temp_117 = temp_133;
        temp_125 = temp_131 * fp_c6.data[5].x;
        temp_126 = temp_132 * fp_c6.data[5].y;
        temp_127 = temp_133 * fp_c6.data[5].z;
        temp_118 = intBitsToFloat(temp_128);
    }
    temp_134 = temp_124;
    temp_135 = temp_115;
    temp_136 = temp_116;
    temp_137 = temp_117;
    temp_138 = temp_125;
    temp_139 = temp_126;
    temp_140 = temp_127;
    temp_141 = temp_118;
    temp_142 = temp_141;
    temp_143 = temp_137;
    temp_144 = temp_135;
    temp_145 = temp_136;
    temp_146 = temp_134;
    if (!temp_81)
    {
        temp_142 = 0.0;
    }
    temp_147 = temp_142;
    temp_148 = temp_147;
    if (!temp_81)
    {
        temp_143 = temp_89;
    }
    temp_149 = temp_143;
    temp_150 = temp_149;
    if (!temp_81)
    {
        temp_144 = temp_87;
        temp_145 = temp_93;
    }
    temp_151 = temp_144;
    temp_152 = temp_145;
    temp_153 = temp_151;
    temp_154 = temp_152;
    if (!(!temp_81))
    {
        temp_155 = temp_42 + (temp_35 + temp_41);
        temp_156 = 1.0 / temp_80 * 0.488602519;
        temp_157 = (temp_37 + (temp_33 + temp_38)) * temp_156;
        temp_158 = (temp_39 + (temp_34 + temp_40)) * temp_156;
        temp_159 = temp_155 * temp_156;
        temp_160 = fma(temp_158, temp_158, temp_157 * temp_157);
        temp_161 = fma(temp_159, temp_159, temp_160);
        temp_162 = sqrt(temp_161) > 0.0;
        temp_163 = temp_134;
        temp_164 = temp_155;
        temp_165 = temp_156;
        temp_166 = temp_160;
        temp_119 = floatBitsToInt(temp_157);
        temp_148 = sqrt(temp_161);
        if (temp_162)
        {
            temp_163 = inversesqrt(temp_161);
        }
        temp_167 = temp_163;
        if (!temp_162)
        {
            temp_164 = temp_87;
            temp_165 = temp_93;
            temp_166 = temp_89;
        }
        temp_168 = temp_164;
        temp_169 = temp_165;
        temp_170 = temp_166;
        temp_171 = temp_170;
        temp_172 = temp_168;
        temp_173 = temp_169;
        if (temp_162)
        {
            temp_146 = temp_167;
        }
        temp_174 = temp_146;
        if (temp_162)
        {
            temp_171 = temp_158 * temp_174;
        }
        temp_175 = temp_171;
        temp_150 = temp_175;
        if (temp_162)
        {
            temp_172 = temp_157 * temp_174;
            temp_173 = temp_159 * temp_174;
        }
        temp_176 = temp_172;
        temp_177 = temp_173;
        temp_153 = temp_176;
        temp_154 = temp_177;
    }
    temp_178 = temp_153;
    temp_179 = temp_154;
    temp_180 = temp_150;
    temp_181 = temp_119;
    temp_182 = temp_148;
    temp_183 = temp_178 * 0.325735092;
    temp_184 = temp_97 * exp2(temp_95 * log2(abs(clamp(fma(fma(temp_93, temp_35, fma(temp_89, temp_34, temp_87 * temp_33)) * (1.0 / temp_84), 0.5, 0.5), 0.0, 1.0)))) * 2.0;
    temp_185 = temp_179 * 0.325735092;
    temp_186 = temp_180 * 0.325735092;
    temp_187 = temp_14 != 0.0;
    temp_188 = temp_101 * exp2(fma(temp_109, 2.0, 1.0) * log2(abs(clamp(fma(fma(temp_93, temp_42, fma(temp_89, temp_39, temp_87 * temp_37)) * (1.0 / temp_88), 0.5, 0.5), 0.0, 1.0)))) * 2.0;
    temp_189 = fma(clamp((temp_73 + (-(temp_86))) * (1.0 / temp_97), 0.0, 1.0), temp_73 + (-(temp_184)), temp_184);
    temp_190 = temp_99 * exp2(fma(temp_108, 2.0, 1.0) * log2(abs(clamp(fma(fma(temp_93, temp_41, fma(temp_89, temp_40, temp_87 * temp_38)) * (1.0 / temp_90), 0.5, 0.5), 0.0, 1.0)))) * 2.0;
    temp_191 = !(temp_14 < (-(temp_62)) && temp_187 || temp_15 > (-(temp_62)) && !temp_187) ? 0.0 : 1.0;
    temp_192 = fma(exp2(log2(abs(temp_111)) * fp_c6.data[67].z), (-(fp_c6.data[67].x)) + fp_c6.data[67].y, fp_c6.data[67].x);
    temp_193 = ((-(clamp(((-(temp_8)) + (fma(textureLod(fp_t_tcb_2A, vec3((temp_9 + (-(fp_c6.data[57].x))) * fp_c6.data[58].x, (temp_10 + (-(fp_c6.data[57].y))) * fp_c6.data[58].y, float(int(clamp(uint(max(roundEven(fp_c6.data[58].w + 1.0), 0.0)), 0u, 0xFFFFu)))), 0.0).x, fp_c6.data[58].z, fp_c6.data[57].z) + -0.100000001)) * 5.0, 0.0, 1.0))) + 1.0) * fp_c6.data[55].x * fp_c5.data[50].z;
    temp_194 = fma(temp_104, temp_192, temp_9);
    temp_195 = fma(temp_98, temp_192, temp_8);
    temp_196 = fma(temp_105, temp_192, temp_10);
    temp_197 = temp_19.y * 6.28318548 * 0.159154937;
    temp_198 = clamp(max(max(0.0, temp_193), max(max(0.0, temp_19.x), fp_c6.data[55].y)) + fp_c6.data[55].w, 0.0, 1.0);
    temp_199 = temp_193 * fp_c6.data[55].z;
    temp_200 = 0.0 != fp_c5.data[50].y;
    temp_201 = temp_198 * ((-(temp_191)) + 1.0);
    temp_202 = fma(clamp((temp_78 + (-(temp_91))) * (1.0 / temp_101), 0.0, 1.0), temp_78 + (-(temp_188)), temp_188);
    temp_203 = clamp(fma(temp_201, 1.81818175, -0.818181753), 0.0, 1.0) * 0.5;
    temp_204 = fma((-(temp_62)), fp_c6.data[66].z, 1.0) * fma(exp2(log2(abs(clamp(fma((-(fma(temp_103, fp_c6.data[112].w, temp_93))), fp_c6.data[23].z, fma((-(fma(temp_96, fp_c6.data[112].w, temp_87))), fp_c6.data[23].y, (-(fma(temp_100, fp_c6.data[112].w, temp_89) * fp_c6.data[23].x)))), 0.0, 1.0))) * fp_c6.data[112].z), (-(fp_c6.data[112].x)) + fp_c6.data[112].y, fp_c6.data[112].x);
    temp_205 = fma(temp_203, temp_30 + (-(temp_85)), temp_85);
    temp_206 = fma(temp_203, temp_31 + (-(temp_83)), temp_83);
    temp_207 = fma(temp_203, temp_59 + (-(temp_82)), temp_82);
    temp_208 = temp_199 * cos((temp_197 - roundEven(temp_197)) * 6.28318548);
    temp_209 = fma(temp_207, (-(fp_c3.data[0].y)), (-(temp_205 * (-(fp_c3.data[1].y)))));
    temp_210 = fma(temp_205, (-(fp_c3.data[2].y)), (-(temp_206 * (-(fp_c3.data[0].y)))));
    temp_211 = temp_199 * sin((temp_197 - roundEven(temp_197)) * 6.28318548);
    temp_212 = fma(temp_206, (-(fp_c3.data[1].y)), (-(temp_207 * (-(fp_c3.data[2].y)))));
    temp_213 = fma(fma(temp_206, temp_212, (-(temp_205 * temp_209))), temp_211, fma(temp_210, temp_208, temp_207));
    temp_214 = fma(fma(temp_207, temp_209, (-(temp_206 * temp_210))), temp_211, fma(temp_212, temp_208, temp_205));
    temp_215 = fma(fma(temp_205, temp_210, (-(temp_207 * temp_212))), temp_211, fma(temp_209, temp_208, temp_206));
    temp_216 = fma(temp_215, temp_215, fma(temp_214, temp_214, temp_213 * temp_213));
    temp_217 = (-(temp_18)) + fma(temp_18, 0.300000012, 0.100000001);
    temp_218 = fma(clamp(0.0 + temp_201, 0.0, 1.0), temp_217, temp_18);
    temp_219 = temp_217;
    temp_220 = temp_216;
    temp_221 = temp_215;
    temp_222 = temp_202;
    temp_223 = temp_189;
    temp_224 = temp_181;
    if (!temp_200)
    {
        temp_219 = temp_21;
    }
    temp_225 = temp_219;
    temp_226 = temp_225;
    if (!temp_200)
    {
        temp_220 = temp_22;
    }
    temp_227 = temp_220;
    temp_228 = temp_215 * inversesqrt(temp_216);
    temp_229 = temp_214 * inversesqrt(temp_216);
    temp_230 = temp_213 * inversesqrt(temp_216);
    temp_231 = temp_227;
    if (!temp_200)
    {
        temp_221 = temp_23;
    }
    temp_232 = temp_221;
    temp_233 = temp_232;
    if (!(!temp_200))
    {
        temp_234 = fma(fp_c5.data[50].y, -0.800000012, 1.0);
        temp_235 = clamp(fma(max(temp_191, temp_198), 1.81818175, -0.818181753), 0.0, 1.0);
        temp_236 = fma(fma(clamp(0.0 + temp_22, 0.0, 1.0), temp_234, (-(temp_22))), fp_c5.data[50].y, temp_22);
        temp_237 = fma(fma(clamp(temp_21 * 1.20000005, 0.0, 1.0), temp_234, (-(temp_21))), fp_c5.data[50].y, temp_21);
        temp_238 = fma(fma(clamp(temp_23 * 0.800000012, 0.0, 1.0), temp_234, (-(temp_23))), fp_c5.data[50].y, temp_23);
        temp_239 = fma(temp_238, 0.114399999, fma(temp_237, 0.298900008, temp_236 * 0.586600006));
        temp_240 = (-(clamp(temp_239 * 77.0238037, 0.0, 1.0))) + 1.0;
        temp_241 = fma(temp_240, (-(temp_237)) + min(temp_21, temp_237 + 0.0149999997), temp_237);
        temp_242 = fma(temp_240, (-(temp_236)) + min(temp_22, temp_236 + 0.0149999997), temp_236);
        temp_243 = fma(temp_240, (-(temp_238)) + min(temp_23, temp_238 + 0.0149999997), temp_238);
        temp_244 = clamp(fma(temp_239, 7.77405453, -6.77405453), 0.0, 1.0);
        temp_231 = fma(temp_235, (-(temp_22)) + fma(temp_244, (-(temp_242)) + max(temp_22, temp_242 + -0.100000001), temp_242), temp_22);
        temp_226 = fma(temp_235, (-(temp_21)) + fma(temp_244, (-(temp_241)) + max(temp_21, temp_241 + -0.100000001), temp_241), temp_21);
        temp_233 = fma(temp_235, (-(temp_23)) + fma(temp_244, (-(temp_243)) + max(temp_23, temp_243 + -0.100000001), temp_243), temp_23);
    }
    temp_245 = temp_231;
    temp_246 = temp_226;
    temp_247 = temp_233;
    temp_248 = fma(fma(temp_69 + (-(temp_230)), fp_c6.data[112].w, temp_230), temp_204, temp_58);
    temp_249 = fma(fma(temp_65 + (-(temp_229)), fp_c6.data[112].w, temp_229), temp_204, temp_63);
    temp_250 = fma(fma(temp_70 + (-(temp_228)), fp_c6.data[112].w, temp_228), temp_204, temp_62);
    temp_251 = fma(temp_62, temp_62, fma(temp_63, temp_63, temp_58 * temp_58));
    temp_252 = max(0.0, clamp(fma(temp_10, fp_c3.data[0x319].z, fma(temp_9, fp_c3.data[0x319].x, temp_8 * fp_c3.data[0x319].y)) + fp_c3.data[0x319].w, 0.0, 1.0) > temp_17 ? 1.0 : 0.0);
    temp_253 = fma(temp_250, fp_c3.data[0x304].z, fma(temp_249, fp_c3.data[0x304].x, temp_248 * fp_c3.data[0x304].y));
    temp_254 = fma(temp_250, fp_c3.data[0x305].z, fma(temp_249, fp_c3.data[0x305].x, temp_248 * fp_c3.data[0x305].y));
    temp_255 = temp_252 < 1.0 && 0.0 != fp_c6.data[64].z;
    temp_256 = fma(temp_250, fp_c3.data[0x30F].z, fma(temp_249, fp_c3.data[0x30F].x, temp_248 * fp_c3.data[0x30F].y));
    temp_257 = temp_58 * fp_c3.data[39].y;
    temp_258 = temp_58 * inversesqrt(temp_251);
    temp_259 = fma(temp_250, fp_c3.data[0x308].z, fma(temp_249, fp_c3.data[0x308].x, temp_248 * fp_c3.data[0x308].y));
    temp_260 = temp_63 * inversesqrt(temp_251);
    temp_261 = fma(temp_62, fp_c3.data[35].z, fma(temp_63, fp_c3.data[35].x, temp_58 * fp_c3.data[35].y));
    temp_262 = fma(temp_62, fp_c3.data[36].z, fma(temp_63, fp_c3.data[36].x, temp_58 * fp_c3.data[36].y));
    temp_263 = fma(temp_62, fp_c3.data[38].z, fma(temp_63, fp_c3.data[38].x, temp_58 * fp_c3.data[38].y));
    temp_264 = fma(temp_62, fp_c3.data[39].z, fma(temp_63, fp_c3.data[39].x, temp_257));
    temp_265 = fma(temp_62, fp_c3.data[40].z, fma(temp_63, fp_c3.data[40].x, temp_58 * fp_c3.data[40].y));
    temp_266 = temp_62 * inversesqrt(temp_251);
    temp_267 = fma(temp_266, fp_c3.data[11].z, fma(temp_260, fp_c3.data[11].x, temp_258 * fp_c3.data[11].y));
    temp_268 = fma(temp_266, fp_c3.data[12].z, fma(temp_260, fp_c3.data[12].x, temp_258 * fp_c3.data[12].y));
    temp_269 = fma(temp_266, fp_c3.data[13].z, fma(temp_260, fp_c3.data[13].x, temp_258 * fp_c3.data[13].y));
    temp_270 = temp_251;
    temp_271 = temp_261;
    temp_272 = temp_262;
    temp_273 = floatBitsToInt(temp_263);
    temp_274 = floatBitsToInt(temp_264);
    temp_275 = floatBitsToInt(temp_253);
    temp_276 = floatBitsToInt(temp_254);
    temp_277 = floatBitsToInt(temp_256);
    temp_278 = temp_259;
    temp_279 = floatBitsToInt(temp_257);
    temp_280 = floatBitsToInt(temp_265);
    temp_281 = floatBitsToInt(temp_252);
    if (!temp_255)
    {
        temp_270 = 0.0;
    }
    temp_282 = temp_270;
    temp_283 = temp_282;
    temp_284 = (undef != 0);
    if (!(!temp_255))
    {
        temp_285 = (-(temp_62)) > fp_c3.data[0x315].y;
        temp_286 = fma(temp_250, fp_c3.data[0x307].z, fma(temp_249, fp_c3.data[0x307].x, temp_248 * fp_c3.data[0x307].y)) + fp_c3.data[0x307].w;
        temp_287 = fma(temp_250, fp_c3.data[0x30B].z, fma(temp_249, fp_c3.data[0x30B].x, temp_248 * fp_c3.data[0x30B].y)) + fp_c3.data[0x30B].w;
        temp_288 = temp_256 + fp_c3.data[0x30F].w;
        temp_289 = temp_253 + fp_c3.data[0x304].w;
        temp_290 = temp_254 + fp_c3.data[0x305].w;
        temp_291 = fma(temp_250, fp_c3.data[0x306].z, fma(temp_249, fp_c3.data[0x306].x, temp_248 * fp_c3.data[0x306].y)) + fp_c3.data[0x306].w;
        temp_292 = temp_259 + fp_c3.data[0x308].w;
        temp_293 = fma(temp_250, fp_c3.data[0x309].z, fma(temp_249, fp_c3.data[0x309].x, temp_248 * fp_c3.data[0x309].y)) + fp_c3.data[0x309].w;
        temp_294 = 2;
        temp_275 = floatBitsToInt(temp_289);
        temp_276 = floatBitsToInt(temp_290);
        temp_277 = floatBitsToInt(temp_288);
        temp_278 = temp_292;
        if (!temp_285)
        {
            temp_294 = 1;
        }
        temp_295 = temp_294;
        temp_296 = fma(temp_250, fp_c3.data[0x30A].z, fma(temp_249, fp_c3.data[0x30A].x, temp_248 * fp_c3.data[0x30A].y)) + fp_c3.data[0x30A].w;
        temp_297 = temp_295;
        if (!((-(temp_62)) > fp_c3.data[0x315].x))
        {
            temp_297 = !temp_285 ? 0 : 1;
        }
        temp_298 = temp_297;
        temp_299 = fma(temp_250, fp_c3.data[0x30C].z, fma(temp_249, fp_c3.data[0x30C].x, temp_248 * fp_c3.data[0x30C].y)) + fp_c3.data[0x30C].w;
        temp_300 = fma(temp_250, fp_c3.data[0x30D].z, fma(temp_249, fp_c3.data[0x30D].x, temp_248 * fp_c3.data[0x30D].y)) + fp_c3.data[0x30D].w;
        temp_301 = fma(temp_250, fp_c3.data[0x30E].z, fma(temp_249, fp_c3.data[0x30E].x, temp_248 * fp_c3.data[0x30E].y)) + fp_c3.data[0x30E].w;
        temp_302 = temp_298 + 1;
        temp_303 = intBitsToFloat(temp_298);
        if (!((-(temp_62)) > fp_c3.data[0x315].z))
        {
            temp_302 = temp_298;
        }
        temp_304 = temp_302;
        temp_305 = min(temp_304, 2) << 4;
        temp_306 = temp_305 == 0;
        temp_307 = temp_305 == 16;
        temp_308 = temp_305 == 32;
        temp_309 = temp_308;
        temp_310 = intBitsToFloat(temp_304);
        if (temp_306)
        {
            temp_222 = temp_286;
        }
        temp_311 = temp_222;
        temp_312 = temp_311;
        if (temp_307)
        {
            temp_312 = temp_287;
        }
        temp_313 = temp_312;
        temp_314 = temp_313;
        if (temp_308)
        {
            temp_314 = temp_288;
        }
        temp_315 = temp_314;
        if (temp_306)
        {
            temp_303 = temp_289;
            temp_223 = temp_290;
        }
        temp_316 = temp_303;
        temp_317 = temp_223;
        temp_318 = 1.0 / temp_315;
        temp_319 = temp_316;
        temp_320 = temp_317;
        if (temp_306)
        {
            temp_271 = temp_291;
        }
        temp_321 = temp_271;
        temp_322 = temp_321;
        if (temp_307)
        {
            temp_319 = temp_292;
            temp_320 = temp_293;
            temp_322 = temp_296;
        }
        temp_323 = temp_319;
        temp_324 = temp_320;
        temp_325 = temp_322;
        temp_326 = temp_323;
        temp_327 = temp_324;
        temp_328 = temp_325;
        if (temp_308)
        {
            temp_326 = temp_299;
            temp_327 = temp_300;
            temp_328 = temp_301;
        }
        temp_329 = temp_326;
        temp_330 = temp_327;
        temp_331 = temp_328;
        temp_332 = temp_318 * temp_329;
        temp_333 = temp_318 * temp_330;
        temp_334 = clamp(temp_318 * temp_331, 0.0, 1.0);
        temp_335 = texture(fp_t_tcb_2E, vec4(temp_332, temp_333, float(int(clamp(uint(max(roundEven(float(temp_304)), 0.0)), 0u, 0xFFFFu))), temp_334));
        temp_336 = temp_304 != 0;
        temp_337 = floatBitsToInt(temp_318);
        temp_338 = temp_332;
        temp_339 = temp_332;
        temp_340 = temp_333;
        temp_341 = temp_334;
        if (!temp_336)
        {
            temp_337 = -1;
            temp_272 = 0.0;
        }
        temp_342 = temp_337;
        temp_343 = temp_272;
        temp_344 = temp_342;
        temp_345 = temp_343;
        temp_274 = floatBitsToInt(temp_335);
        if (!(!temp_336))
        {
            temp_346 = temp_304 + -1;
            temp_347 = temp_346 << 2;
            temp_348 = temp_347 == 0;
            temp_349 = temp_347 == 4;
            temp_350 = temp_347 == 8;
            temp_351 = temp_347 == 12;
            temp_352 = intBitsToFloat(temp_347);
            temp_309 = temp_350;
            if (temp_348)
            {
                temp_352 = fp_c6.data[65].x;
            }
            temp_353 = temp_352;
            temp_354 = temp_353;
            if (temp_349)
            {
                temp_354 = fp_c6.data[65].y;
            }
            temp_355 = temp_354;
            temp_356 = temp_355;
            if (temp_350)
            {
                temp_356 = fp_c6.data[65].z;
            }
            temp_357 = temp_356;
            temp_358 = temp_357;
            if (temp_351)
            {
                temp_358 = fp_c6.data[65].w;
            }
            temp_359 = temp_358;
            if (temp_348)
            {
                temp_338 = fp_c3.data[0x315].x;
            }
            temp_360 = temp_338;
            temp_361 = temp_360;
            if (temp_349)
            {
                temp_361 = fp_c3.data[0x315].y;
            }
            temp_362 = temp_361;
            temp_363 = 1.0 / temp_359;
            temp_364 = temp_362;
            if (temp_350)
            {
                temp_364 = fp_c3.data[0x315].z;
            }
            temp_365 = temp_364;
            temp_366 = temp_365;
            if (temp_351)
            {
                temp_366 = fp_c3.data[0x315].w;
            }
            temp_367 = temp_366;
            temp_368 = (-(temp_62)) + (-(temp_367));
            temp_344 = !(!(temp_368 < temp_359)) ? temp_346 : -1;
            temp_339 = temp_368;
            temp_340 = temp_363;
            temp_345 = clamp(temp_368 * temp_363, 0.0, 1.0);
        }
        temp_369 = temp_344;
        temp_370 = temp_339;
        temp_371 = temp_340;
        temp_372 = temp_345;
        temp_373 = temp_309;
        temp_374 = temp_369 != -1;
        temp_375 = clamp(fma((-(temp_62)), fp_c6.data[66].x, (-(fp_c6.data[66].y))), 0.0, 1.0);
        temp_376 = temp_371;
        temp_377 = temp_370;
        temp_378 = temp_373;
        temp_273 = floatBitsToInt(temp_375);
        if (!temp_374)
        {
            temp_376 = temp_335;
        }
        temp_379 = temp_376;
        temp_380 = temp_379;
        temp_381 = temp_379;
        if (!(!temp_374))
        {
            temp_382 = min(temp_369, 2) << 4;
            temp_383 = temp_382 == 0;
            temp_384 = temp_382 == 16;
            temp_385 = temp_382 == 32;
            temp_378 = temp_385;
            if (temp_383)
            {
                temp_310 = temp_286;
            }
            temp_386 = temp_310;
            temp_387 = temp_386;
            if (temp_384)
            {
                temp_387 = temp_287;
            }
            temp_388 = temp_387;
            temp_389 = temp_388;
            if (temp_385)
            {
                temp_389 = temp_288;
            }
            temp_390 = temp_389;
            if (temp_383)
            {
                temp_377 = temp_289;
            }
            temp_391 = temp_377;
            temp_392 = 1.0 / temp_390;
            temp_393 = temp_391;
            if (temp_384)
            {
                temp_393 = temp_292;
            }
            temp_394 = temp_393;
            temp_395 = temp_394;
            if (temp_383)
            {
                temp_380 = temp_290;
                temp_341 = temp_291;
            }
            temp_396 = temp_380;
            temp_397 = temp_341;
            temp_398 = temp_396;
            temp_399 = temp_397;
            if (temp_385)
            {
                temp_395 = temp_299;
            }
            temp_400 = temp_395;
            if (temp_384)
            {
                temp_398 = temp_293;
                temp_399 = temp_296;
            }
            temp_401 = temp_398;
            temp_402 = temp_399;
            temp_403 = temp_401;
            temp_404 = temp_402;
            if (temp_385)
            {
                temp_403 = temp_300;
                temp_404 = temp_301;
            }
            temp_405 = temp_403;
            temp_406 = temp_404;
            temp_407 = texture(fp_t_tcb_2E, vec4(temp_392 * temp_400, temp_392 * temp_405, float(int(clamp(uint(max(roundEven(float(temp_369)), 0.0)), 0u, 0xFFFFu))), clamp(temp_392 * temp_406, 0.0, 1.0)));
            temp_381 = fma((-(temp_335)) + temp_407, temp_372, temp_335);
        }
        temp_408 = temp_381;
        temp_409 = temp_378;
        temp_283 = max(0.0, (-(fma(temp_375, (-(temp_408)) + 1.0, temp_408))) + 1.0);
        temp_284 = temp_409;
    }
    temp_410 = temp_283;
    temp_411 = temp_273;
    temp_412 = temp_274;
    temp_413 = temp_275;
    temp_414 = temp_276;
    temp_415 = temp_284;
    temp_416 = temp_277;
    temp_417 = temp_278;
    temp_418 = 0.0 != fp_c6.data[64].w;
    temp_419 = temp_417;
    temp_420 = temp_411;
    temp_421 = temp_412;
    temp_422 = temp_413;
    temp_423 = temp_414;
    temp_424 = temp_415;
    temp_425 = temp_416;
    temp_426 = temp_410;
    temp_427 = temp_410;
    if (!temp_418)
    {
        temp_419 = 1.0;
    }
    temp_428 = temp_419;
    temp_429 = temp_428;
    temp_430 = temp_428;
    temp_431 = undef;
    temp_432 = undef;
    if (!(!temp_418))
    {
        temp_433 = (min(max(0, int(trunc(log2(max(temp_62 * fp_c3.data[151].x, 1.0)) * 0.693147182 * fp_c3.data[150].w))), -2 + floatBitsToInt(fp_c3.data[149].z) + 1) * floatBitsToInt(fp_c3.data[148].y) + min(max(0, int(trunc(temp_6 * float(floatBitsToInt(fp_c3.data[148].x))))), -2 + floatBitsToInt(fp_c3.data[148].x) + 1) * floatBitsToInt(fp_c3.data[149].y) + min(max(0, int(trunc(temp_5 * float(floatBitsToInt(fp_c3.data[149].y))))), -2 + floatBitsToInt(fp_c3.data[149].y) + 1)) * floatBitsToInt(fp_c3.data[148].w) + floatBitsToInt(fp_c3.data[148].z) << 2;
        temp_433 = floatBitsToInt(readInvocationARB(intBitsToFloat(temp_433), gl_SubGroupInvocationARB & 0xFFFFFFFCu));
        temp_434 = uintBitsToFloat(fp_s0.data[int(uint(temp_433 + 8) >> 2)]);
        temp_435 = floatBitsToInt(temp_434) > 0;
        if (!temp_435)
        {
            temp_429 = 1.0;
        }
        temp_436 = temp_429;
        temp_437 = temp_436;
        temp_438 = undef;
        temp_439 = undef;
        if (!(!temp_435))
        {
            temp_440 = 0;
            temp_441 = intBitsToFloat(undef);
            temp_442 = undef;
            temp_443 = undef;
            temp_444 = 0.0;
            temp_445 = 0.0;
            temp_446 = temp_410;
            temp_447 = 1.0;
            temp_448 = undef;
            temp_449 = undef;
            do
            {
                temp_450 = temp_440;
                temp_451 = temp_420;
                temp_452 = temp_279;
                temp_453 = temp_421;
                temp_454 = temp_280;
                temp_455 = temp_422;
                temp_456 = temp_423;
                temp_457 = temp_424;
                temp_458 = temp_425;
                temp_459 = temp_224;
                temp_460 = temp_441;
                temp_461 = temp_442;
                temp_462 = temp_443;
                temp_463 = temp_444;
                temp_464 = temp_445;
                temp_465 = floatBitsToInt(temp_446);
                temp_466 = temp_447;
                temp_467 = temp_448;
                temp_468 = temp_449;
                temp_469 = uintBitsToFloat(fp_s0.data[int(uint(int(fp_s0.data[int(uint(temp_433 + 12) >> 2)]) + floatBitsToInt(fp_c3.data[149].x) + temp_450 << 2) >> 2)]);
                temp_470 = floatBitsToInt(temp_469) * 96;
                temp_471 = temp_470 + 96;
                temp_472 = uintBitsToFloat(fp_s1.data[int(uint(temp_471) >> 2)]);
                temp_473 = uintBitsToFloat(fp_s1.data[int(uint(temp_471 + 8) >> 2)]);
                temp_474 = uintBitsToFloat(fp_s1.data[int(uint(temp_471 + 12) >> 2)]);
                temp_475 = temp_450 + 1;
                temp_476 = temp_470 + 80;
                temp_440 = temp_475;
                temp_477 = temp_457;
                temp_478 = temp_460;
                temp_479 = temp_461;
                temp_480 = temp_462;
                temp_481 = temp_463;
                temp_482 = temp_458;
                temp_483 = temp_459;
                temp_484 = temp_460;
                temp_485 = temp_461;
                temp_486 = temp_462;
                temp_487 = temp_463;
                temp_488 = temp_464;
                temp_489 = temp_467;
                temp_490 = intBitsToFloat(temp_465);
                temp_491 = temp_466;
                temp_492 = temp_451;
                temp_493 = temp_452;
                temp_494 = temp_453;
                temp_495 = temp_454;
                temp_496 = temp_455;
                temp_497 = temp_456;
                temp_498 = temp_457;
                temp_499 = temp_458;
                temp_500 = temp_459;
                temp_501 = temp_460;
                temp_502 = temp_461;
                temp_503 = temp_462;
                temp_504 = temp_463;
                temp_505 = temp_464;
                temp_506 = temp_465;
                temp_507 = temp_466;
                temp_508 = temp_467;
                temp_509 = temp_468;
                if (!(int(fp_s1.data[int(uint(temp_470 + 16) >> 2)]) != 202 || !((floatBitsToInt(temp_472) | int(fp_s1.data[int(uint(temp_471 + 4) >> 2)])) != 0)))
                {
                    temp_510 = floatBitsToInt(temp_469) * 96 + 32;
                    temp_511 = temp_510 + 32;
                    temp_512 = temp_510 + 16;
                    temp_513 = uintBitsToFloat(fp_s1.data[int(uint(temp_510 + 4) >> 2)]);
                    temp_514 = uintBitsToFloat(fp_s1.data[int(uint(temp_510 + 8) >> 2)]);
                    temp_515 = uintBitsToFloat(fp_s1.data[int(uint(temp_510 + 12) >> 2)]);
                    temp_516 = uintBitsToFloat(fp_s1.data[int(uint(temp_511 + 12) >> 2)]) + fma(temp_196, uintBitsToFloat(fp_s1.data[int(uint(temp_511 + 8) >> 2)]), fma(temp_194, uintBitsToFloat(fp_s1.data[int(uint(temp_511) >> 2)]), temp_195 * uintBitsToFloat(fp_s1.data[int(uint(temp_511 + 4) >> 2)])));
                    temp_517 = fma(temp_194, uintBitsToFloat(fp_s1.data[int(uint(temp_512) >> 2)]), temp_195 * uintBitsToFloat(fp_s1.data[int(uint(temp_512 + 4) >> 2)]));
                    temp_518 = uintBitsToFloat(fp_s1.data[int(uint(temp_512 + 12) >> 2)]) + fma(temp_196, uintBitsToFloat(fp_s1.data[int(uint(temp_512 + 8) >> 2)]), temp_517);
                    temp_519 = temp_515 + fma(temp_196, temp_514, fma(temp_194, uintBitsToFloat(fp_s1.data[int(uint(temp_510) >> 2)]), temp_195 * temp_513));
                    temp_520 = floatBitsToInt(temp_513);
                    temp_521 = floatBitsToInt(temp_514);
                    temp_522 = floatBitsToInt(temp_515);
                    temp_523 = floatBitsToInt(temp_519);
                    temp_524 = floatBitsToInt(temp_518);
                    temp_525 = floatBitsToInt(temp_517);
                    temp_526 = floatBitsToInt(temp_519);
                    temp_527 = floatBitsToInt(temp_518);
                    temp_492 = floatBitsToInt(temp_513);
                    temp_493 = floatBitsToInt(temp_514);
                    temp_494 = floatBitsToInt(temp_515);
                    temp_495 = floatBitsToInt(temp_517);
                    temp_496 = floatBitsToInt(temp_519);
                    temp_497 = floatBitsToInt(temp_518);
                    if (!(temp_516 >= 1.0))
                    {
                        temp_528 = uintBitsToFloat(fp_s1.data[int(uint(temp_476) >> 2)]);
                        temp_529 = uintBitsToFloat(fp_s1.data[int(uint(temp_476 + 4) >> 2)]);
                        temp_530 = uintBitsToFloat(fp_s1.data[int(uint(temp_476 + 8) >> 2)]);
                        temp_531 = uintBitsToFloat(fp_s1.data[int(uint(temp_476 + 12) >> 2)]);
                        temp_532 = float(bitfieldExtract(floatBitsToUint(temp_528) >> 2, 0, 2));
                        temp_533 = temp_532 != 1.0;
                        temp_534 = temp_533;
                        if (!temp_533)
                        {
                            temp_477 = false;
                        }
                        temp_535 = temp_477;
                        temp_536 = temp_535;
                        if (!(!temp_533))
                        {
                            temp_537 = fma(abs(fma(temp_5, 2.0, -1.0) * fp_c3.data[15].z) * 0.714285731 * (abs(fma(temp_5, 2.0, -1.0) * fp_c3.data[15].z) * 0.714285731), -0.899999976, 0.899999976);
                            temp_538 = (temp_532 + -1.0) * ((-(abs(fma(temp_6, 2.0, -1.0) * fp_c6.data[40].y))) + temp_537);
                            temp_520 = floatBitsToInt(temp_538);
                            temp_521 = floatBitsToInt(temp_537);
                            temp_522 = 0x3F666666;
                            temp_536 = temp_538 < 0.0;
                        }
                        temp_539 = temp_520;
                        temp_540 = temp_521;
                        temp_541 = temp_522;
                        temp_542 = temp_536;
                        temp_543 = temp_539;
                        temp_544 = temp_540;
                        temp_545 = temp_541;
                        temp_546 = temp_542;
                        if (temp_542)
                        {
                            temp_534 = false;
                        }
                        temp_547 = temp_534;
                        temp_548 = bitfieldExtract(floatBitsToUint(temp_473), 0, 4);
                        temp_549 = float(bitfieldExtract(floatBitsToUint(temp_473) >> 4, 0, 12));
                        temp_550 = bitfieldExtract(floatBitsToUint(temp_528), 0, 2);
                        temp_551 = float(bitfieldExtract(floatBitsToUint(temp_528) >> 4, 0, 12));
                        temp_552 = temp_547;
                        temp_553 = temp_547;
                        temp_509 = floatBitsToInt(temp_549);
                        if (!temp_542)
                        {
                            temp_554 = float(bitfieldExtract(floatBitsToUint(temp_530), 8, 8));
                            temp_555 = int(temp_548) != 2;
                            temp_556 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_531)).y;
                            temp_557 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_529)).x;
                            temp_558 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_531)).x + fp_c3.data[12].w;
                            temp_559 = temp_556 + temp_558;
                            temp_560 = (-(temp_559)) + ((-(temp_556)) + temp_558);
                            temp_561 = float(bitfieldExtract(floatBitsToUint(temp_530), 16, 8));
                            temp_562 = ((-(temp_554)) + float(bitfieldExtract(floatBitsToUint(temp_530), 0, 8))) * 0.00392156886;
                            temp_563 = 1.0 / temp_560;
                            temp_564 = float(bitfieldExtract(floatBitsToUint(temp_528), 24, 8));
                            temp_565 = clamp(fma(temp_554, -0.00392156886, (-(temp_516)) + 1.0) * (1.0 / temp_562), 0.0, 1.0) * 0.00392156886;
                            temp_566 = 1.0 / (((-(temp_561)) + float(bitfieldExtract(floatBitsToUint(temp_530), 24, 8))) * 0.00392156886);
                            temp_567 = (-(clamp((sqrt(temp_251) + (-(temp_557))) * (1.0 / ((-(temp_557)) + (-0.0 + unpackHalf2x16(floatBitsToUint(temp_529)).y))), 0.0, 1.0))) + 1.0;
                            temp_568 = clamp(((-(clamp(fma(temp_561, -0.00392156886, (-(clamp((temp_8 + (-(temp_559))) * temp_563, 0.0, 1.0))) + 1.0) * temp_566, 0.0, 1.0))) + 1.0) * (temp_567 * (temp_564 * temp_565)), 0.0, 1.0);
                            temp_569 = clamp(temp_567 * (float(bitfieldExtract(floatBitsToUint(temp_528), 16, 8)) * temp_565), 0.0, 1.0);
                            temp_570 = temp_568;
                            temp_571 = floatBitsToInt(temp_565);
                            temp_572 = floatBitsToInt(temp_560);
                            temp_573 = floatBitsToInt(temp_563);
                            temp_574 = floatBitsToInt(temp_562);
                            temp_575 = floatBitsToInt(temp_564);
                            temp_576 = floatBitsToInt(temp_566);
                            temp_577 = temp_555;
                            temp_578 = temp_555;
                            temp_543 = floatBitsToInt(temp_565);
                            temp_544 = floatBitsToInt(temp_560);
                            temp_545 = floatBitsToInt(temp_563);
                            temp_525 = floatBitsToInt(temp_562);
                            temp_546 = temp_555;
                            temp_482 = floatBitsToInt(temp_564);
                            temp_483 = floatBitsToInt(temp_566);
                            if (!temp_555)
                            {
                                temp_570 = temp_568 * ((-(clamp(sqrt(fma(temp_10 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_474)).y + fp_c3.data[13].w)), temp_10 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_474)).y + fp_c3.data[13].w)), fma(temp_9 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_473)).y + fp_c3.data[11].w)), temp_9 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_473)).y + fp_c3.data[11].w)), (temp_8 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_474)).x + fp_c3.data[12].w))) * (temp_8 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_474)).x + fp_c3.data[12].w)))))) * 3.33333325, 0.0, 1.0))) + 1.0);
                            }
                            temp_579 = temp_570;
                            temp_580 = temp_569 != (-(temp_579));
                            temp_489 = floatBitsToInt(temp_579);
                            if (!temp_580)
                            {
                                temp_552 = false;
                            }
                            temp_581 = temp_552;
                            temp_553 = temp_581;
                            if (!(!temp_580))
                            {
                                temp_582 = int(temp_550) != 0;
                                if (!temp_582)
                                {
                                    temp_583 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_519, temp_518, temp_516), 0.0);
                                    temp_584 = temp_583;
                                }
                                else
                                {
                                    temp_585 = uint(int(min(uint(int(temp_550) + -1), 3u)) << 2) >> 2;
                                    temp_586 = fp_c1.data[int(temp_585 >> 2)][int(temp_585) & 3];
                                    if (!(floatBitsToInt(temp_586) == 0x3B60))
                                    {
                                        temp_587 = floatBitsToInt(temp_586) == 0x3CE0;
                                        if (!temp_587)
                                        {
                                            temp_588 = true;
                                        }
                                    }
                                    if (!temp_587)
                                    {
                                        if (!temp_588)
                                        {
                                            temp_589 = fma(temp_551, 3.05250323E-05, temp_518);
                                            temp_590 = fma(temp_551, 3.05250323E-05, temp_519);
                                            temp_591 = fma(temp_551, -3.05250323E-05, temp_519);
                                            temp_592 = fma(temp_551, -3.05250323E-05, temp_518);
                                            temp_593 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_590, temp_589, temp_516), 0.0);
                                            temp_594 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_591, temp_589, temp_516), 0.0);
                                            temp_595 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_590, temp_592, temp_516), 0.0);
                                            temp_596 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_591, temp_592, temp_516), 0.0);
                                            temp_571 = floatBitsToInt(temp_596);
                                            temp_572 = floatBitsToInt(temp_472);
                                            temp_573 = floatBitsToInt(temp_516);
                                            temp_574 = floatBitsToInt(temp_516);
                                            temp_584 = (temp_593 + temp_594 + temp_595 + temp_596) * 0.25;
                                            temp_481 = temp_472;
                                        }
                                    }
                                    if (false || temp_588 || temp_587)
                                    {
                                        if (!temp_588 || temp_587)
                                        {
                                            temp_587 = false;
                                            temp_597 = fma(temp_551, 6.10500647E-05, temp_518);
                                            temp_598 = fma(temp_551, 6.10500647E-05, temp_519);
                                            temp_599 = fma(temp_551, -6.10500647E-05, temp_519);
                                            temp_600 = fma(temp_551, -6.10500647E-05, temp_518);
                                            temp_601 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_598, temp_597, temp_516), 0.0);
                                            temp_602 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_519, temp_597, temp_516), 0.0);
                                            temp_603 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_599, temp_597, temp_516), 0.0);
                                            temp_604 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_598, temp_518, temp_516), 0.0);
                                            temp_605 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_519, temp_518, temp_516), 0.0);
                                            temp_606 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_599, temp_518, temp_516), 0.0);
                                            temp_607 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_598, temp_600, temp_516), 0.0);
                                            temp_608 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_519, temp_600, temp_516), 0.0);
                                            temp_609 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_599, temp_600, temp_516), 0.0);
                                            temp_571 = floatBitsToInt(temp_597);
                                            temp_572 = floatBitsToInt(temp_598);
                                            temp_573 = floatBitsToInt(temp_604);
                                            temp_574 = floatBitsToInt(temp_607);
                                            temp_575 = floatBitsToInt(temp_609);
                                            temp_576 = floatBitsToInt(temp_516);
                                            temp_584 = (temp_605 + (temp_601 + temp_602 + temp_603 + temp_604) + temp_606 + temp_607 + temp_608 + temp_609) * 0.111111112;
                                            temp_481 = temp_599;
                                        }
                                        if (false || temp_588)
                                        {
                                            temp_588 = false;
                                            temp_610 = int(temp_550) != 3;
                                            if (temp_610)
                                            {
                                                temp_478 = 0.0;
                                            }
                                            temp_611 = temp_478;
                                            temp_584 = temp_611;
                                            if (!temp_610)
                                            {
                                                temp_612 = fma(temp_551, 9.15751007E-05, temp_518);
                                                temp_613 = fma(temp_551, 9.15751007E-05, temp_519);
                                                temp_614 = fma(temp_551, 3.05250323E-05, temp_519);
                                                temp_615 = fma(temp_551, -3.05250323E-05, temp_519);
                                                temp_616 = fma(temp_551, -9.15751007E-05, temp_519);
                                                temp_617 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_613, temp_612, temp_516), 0.0);
                                                temp_618 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_614, temp_612, temp_516), 0.0);
                                                temp_619 = fma(temp_551, 3.05250323E-05, temp_518);
                                                temp_620 = fma(temp_551, -3.05250323E-05, temp_518);
                                                temp_621 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_615, temp_612, temp_516), 0.0);
                                                temp_622 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_616, temp_612, temp_516), 0.0);
                                                temp_623 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_613, temp_619, temp_516), 0.0);
                                                temp_624 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_614, temp_619, temp_516), 0.0);
                                                temp_625 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_615, temp_619, temp_516), 0.0);
                                                temp_626 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_616, temp_619, temp_516), 0.0);
                                                temp_627 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_613, temp_620, temp_516), 0.0);
                                                temp_628 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_614, temp_620, temp_516), 0.0);
                                                temp_629 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_615, temp_620, temp_516), 0.0);
                                                temp_630 = fma(temp_551, -9.15751007E-05, temp_518);
                                                temp_631 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_616, temp_620, temp_516), 0.0);
                                                temp_632 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_613, temp_630, temp_516), 0.0);
                                                temp_633 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_614, temp_630, temp_516), 0.0);
                                                temp_634 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_615, temp_630, temp_516), 0.0);
                                                temp_635 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_616, temp_630, temp_516), 0.0);
                                                temp_636 = temp_617 + temp_618;
                                                temp_637 = temp_636 + temp_621 + temp_622 + temp_623;
                                                temp_638 = temp_629 + (temp_628 + (temp_625 + (temp_624 + temp_637) + temp_626 + temp_627)) + temp_631;
                                                temp_571 = floatBitsToInt(temp_630);
                                                temp_572 = floatBitsToInt(temp_472);
                                                temp_573 = floatBitsToInt(temp_516);
                                                temp_574 = floatBitsToInt(temp_516);
                                                temp_575 = floatBitsToInt(temp_638);
                                                temp_576 = floatBitsToInt(temp_620);
                                                temp_584 = (temp_638 + temp_632 + temp_633 + temp_634 + temp_635) * 0.0625;
                                                temp_479 = floatBitsToInt(temp_636);
                                                temp_480 = floatBitsToInt(temp_637);
                                                temp_481 = temp_615;
                                            }
                                        }
                                    }
                                }
                                temp_639 = temp_571;
                                temp_640 = temp_572;
                                temp_641 = temp_573;
                                temp_642 = temp_574;
                                temp_643 = temp_575;
                                temp_644 = temp_576;
                                temp_645 = temp_584;
                                temp_646 = temp_479;
                                temp_647 = temp_480;
                                temp_648 = temp_481;
                                temp_649 = temp_648;
                                temp_650 = temp_639;
                                temp_651 = temp_640;
                                temp_652 = temp_641;
                                temp_653 = temp_642;
                                temp_654 = temp_643;
                                temp_655 = temp_644;
                                temp_484 = temp_645;
                                temp_485 = temp_646;
                                temp_486 = temp_647;
                                if (!(!(int(temp_548) >= 2)))
                                {
                                    temp_656 = temp_555;
                                    if (!temp_656)
                                    {
                                        temp_657 = fma(temp_549, 6.10500647E-05, temp_518);
                                        temp_658 = fma(temp_549, 6.10500647E-05, temp_519);
                                        temp_659 = fma(temp_549, -6.10500647E-05, temp_519);
                                        temp_660 = fma(temp_549, -6.10500647E-05, temp_518);
                                        temp_661 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_658, temp_657, temp_516), 0.0);
                                        temp_662 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_519, temp_657, temp_516), 0.0);
                                        temp_663 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_659, temp_657, temp_516), 0.0);
                                        temp_664 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_658, temp_518, temp_516), 0.0);
                                        temp_665 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_519, temp_518, temp_516), 0.0);
                                        temp_666 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_659, temp_518, temp_516), 0.0);
                                        temp_667 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_658, temp_660, temp_516), 0.0);
                                        temp_668 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_519, temp_660, temp_516), 0.0);
                                        temp_669 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_659, temp_660, temp_516), 0.0);
                                        temp_650 = floatBitsToInt(temp_663);
                                        temp_651 = floatBitsToInt(temp_472);
                                        temp_652 = floatBitsToInt(temp_664);
                                        temp_653 = floatBitsToInt(temp_665);
                                        temp_654 = floatBitsToInt(temp_667);
                                        temp_655 = floatBitsToInt(temp_669);
                                        temp_670 = (temp_665 + (temp_661 + temp_662 + temp_663 + temp_664) + temp_666 + temp_667 + temp_668 + temp_669) * 0.111111112;
                                        temp_671 = true;
                                    }
                                }
                                if (!temp_671 || temp_656)
                                {
                                    if (!temp_656)
                                    {
                                        temp_672 = int(temp_548) != 1;
                                        temp_577 = temp_672;
                                        temp_578 = temp_672;
                                    }
                                    if (!temp_672 && !temp_656)
                                    {
                                        if (!temp_582)
                                        {
                                            temp_673 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_519, temp_518, temp_516), 0.0);
                                            temp_670 = temp_673;
                                            temp_671 = true;
                                        }
                                        else
                                        {
                                            temp_674 = uint((int(min(uint(int(temp_550) + -1), 3u)) << 2) + 16) >> 2;
                                            temp_675 = fp_c1.data[int(temp_674 >> 2)][int(temp_674) & 3];
                                            if (!(floatBitsToInt(temp_675) == 0x4A60))
                                            {
                                                temp_676 = floatBitsToInt(temp_675) == 0x4BE0;
                                                if (!temp_676)
                                                {
                                                    temp_677 = true;
                                                }
                                            }
                                            if (!temp_676)
                                            {
                                                if (!temp_677)
                                                {
                                                    temp_678 = fma(temp_549, 3.05250323E-05, temp_518);
                                                    temp_679 = fma(temp_549, 3.05250323E-05, temp_519);
                                                    temp_680 = fma(temp_549, -3.05250323E-05, temp_518);
                                                    temp_681 = fma(temp_549, -3.05250323E-05, temp_519);
                                                    temp_682 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_679, temp_678, temp_516), 0.0);
                                                    temp_683 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_681, temp_678, temp_516), 0.0);
                                                    temp_684 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_679, temp_680, temp_516), 0.0);
                                                    temp_685 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_681, temp_680, temp_516), 0.0);
                                                    temp_650 = floatBitsToInt(temp_684);
                                                    temp_651 = floatBitsToInt(temp_472);
                                                    temp_652 = floatBitsToInt(temp_685);
                                                    temp_653 = floatBitsToInt(temp_680);
                                                    temp_523 = floatBitsToInt(temp_681);
                                                    temp_524 = floatBitsToInt(temp_678);
                                                    temp_670 = (temp_682 + temp_683 + temp_684 + temp_685) * 0.25;
                                                    temp_671 = true;
                                                }
                                            }
                                            if (!temp_671 || temp_677 || temp_676)
                                            {
                                                if (!temp_677 || temp_676)
                                                {
                                                    temp_676 = false;
                                                    temp_686 = fma(temp_549, 6.10500647E-05, temp_518);
                                                    temp_687 = fma(temp_549, 6.10500647E-05, temp_519);
                                                    temp_688 = fma(temp_549, -6.10500647E-05, temp_519);
                                                    temp_689 = fma(temp_549, -6.10500647E-05, temp_518);
                                                    temp_690 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_687, temp_686, temp_516), 0.0);
                                                    temp_691 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_519, temp_686, temp_516), 0.0);
                                                    temp_692 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_688, temp_686, temp_516), 0.0);
                                                    temp_693 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_687, temp_518, temp_516), 0.0);
                                                    temp_694 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_519, temp_518, temp_516), 0.0);
                                                    temp_695 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_688, temp_518, temp_516), 0.0);
                                                    temp_696 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_687, temp_689, temp_516), 0.0);
                                                    temp_697 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_519, temp_689, temp_516), 0.0);
                                                    temp_698 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_688, temp_689, temp_516), 0.0);
                                                    temp_650 = floatBitsToInt(temp_692);
                                                    temp_651 = floatBitsToInt(temp_472);
                                                    temp_652 = floatBitsToInt(temp_693);
                                                    temp_653 = floatBitsToInt(temp_694);
                                                    temp_654 = floatBitsToInt(temp_696);
                                                    temp_655 = floatBitsToInt(temp_698);
                                                    temp_670 = (temp_694 + (temp_690 + temp_691 + temp_692 + temp_693) + temp_695 + temp_696 + temp_697 + temp_698) * 0.111111112;
                                                    temp_671 = true;
                                                }
                                                if (!temp_671 || temp_677)
                                                {
                                                    temp_677 = false;
                                                    temp_699 = int(temp_550) != 3;
                                                    if (temp_699)
                                                    {
                                                        temp_649 = 0.0;
                                                    }
                                                    temp_700 = temp_649;
                                                    temp_670 = temp_700;
                                                    temp_671 = temp_699;
                                                    if (!temp_671)
                                                    {
                                                        temp_701 = fma(temp_549, 9.15751007E-05, temp_518);
                                                        temp_702 = fma(temp_549, 9.15751007E-05, temp_519);
                                                        temp_703 = fma(temp_549, 3.05250323E-05, temp_519);
                                                        temp_704 = fma(temp_549, -3.05250323E-05, temp_519);
                                                        temp_705 = fma(temp_549, -9.15751007E-05, temp_519);
                                                        temp_706 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_702, temp_701, temp_516), 0.0);
                                                        temp_707 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_703, temp_701, temp_516), 0.0);
                                                        temp_708 = fma(temp_549, 3.05250323E-05, temp_518);
                                                        temp_709 = fma(temp_549, -3.05250323E-05, temp_518);
                                                        temp_710 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_704, temp_701, temp_516), 0.0);
                                                        temp_711 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_705, temp_701, temp_516), 0.0);
                                                        temp_712 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_702, temp_708, temp_516), 0.0);
                                                        temp_713 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_703, temp_708, temp_516), 0.0);
                                                        temp_714 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_704, temp_708, temp_516), 0.0);
                                                        temp_715 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_705, temp_708, temp_516), 0.0);
                                                        temp_716 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_702, temp_709, temp_516), 0.0);
                                                        temp_717 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_703, temp_709, temp_516), 0.0);
                                                        temp_718 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_704, temp_709, temp_516), 0.0);
                                                        temp_719 = fma(temp_549, -9.15751007E-05, temp_518);
                                                        temp_720 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_705, temp_709, temp_516), 0.0);
                                                        temp_721 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_702, temp_719, temp_516), 0.0);
                                                        temp_722 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_703, temp_719, temp_516), 0.0);
                                                        temp_723 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_704, temp_719, temp_516), 0.0);
                                                        temp_724 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_472) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_472) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_705, temp_719, temp_516), 0.0);
                                                        temp_650 = floatBitsToInt(temp_723);
                                                        temp_651 = floatBitsToInt(temp_472);
                                                        temp_652 = floatBitsToInt(temp_516);
                                                        temp_653 = floatBitsToInt(temp_516);
                                                        temp_523 = floatBitsToInt(temp_472);
                                                        temp_524 = floatBitsToInt(temp_721);
                                                        temp_654 = floatBitsToInt(temp_708);
                                                        temp_655 = floatBitsToInt(temp_709);
                                                        temp_670 = (temp_718 + (temp_717 + (temp_714 + (temp_713 + (temp_706 + temp_707 + temp_710 + temp_711 + temp_712)) + temp_715 + temp_716)) + temp_720 + temp_721 + temp_722 + temp_723 + temp_724) * 0.0625;
                                                        temp_671 = true;
                                                    }
                                                }
                                            }
                                        }
                                    }
                                    else
                                    {
                                        temp_656 = false;
                                        temp_725 = temp_577;
                                        temp_578 = temp_725;
                                        temp_670 = temp_645;
                                    }
                                }
                                temp_671 = false;
                                temp_726 = temp_650;
                                temp_727 = temp_651;
                                temp_728 = temp_652;
                                temp_729 = temp_653;
                                temp_730 = temp_523;
                                temp_731 = temp_524;
                                temp_732 = temp_578;
                                temp_733 = temp_654;
                                temp_734 = temp_655;
                                temp_735 = temp_670;
                                temp_543 = temp_726;
                                temp_544 = temp_727;
                                temp_545 = temp_728;
                                temp_525 = temp_729;
                                temp_526 = temp_730;
                                temp_527 = temp_731;
                                temp_546 = temp_732;
                                temp_482 = temp_733;
                                temp_483 = temp_734;
                                temp_487 = temp_569 * ((-(temp_645)) + 1.0);
                                temp_488 = ((-(temp_735)) + 1.0) * temp_579;
                                temp_553 = true;
                            }
                        }
                        temp_736 = temp_543;
                        temp_737 = temp_544;
                        temp_738 = temp_545;
                        temp_739 = temp_525;
                        temp_740 = temp_526;
                        temp_741 = temp_527;
                        temp_742 = temp_546;
                        temp_743 = temp_482;
                        temp_744 = temp_483;
                        temp_745 = temp_484;
                        temp_746 = temp_485;
                        temp_747 = temp_486;
                        temp_748 = temp_487;
                        temp_749 = temp_488;
                        temp_750 = temp_553;
                        temp_751 = temp_489;
                        temp_492 = temp_736;
                        temp_493 = temp_737;
                        temp_494 = temp_738;
                        temp_495 = temp_739;
                        temp_496 = temp_740;
                        temp_497 = temp_741;
                        temp_498 = temp_742;
                        temp_499 = temp_743;
                        temp_500 = temp_744;
                        temp_501 = temp_745;
                        temp_502 = temp_746;
                        temp_503 = temp_747;
                        temp_504 = temp_748;
                        temp_505 = temp_749;
                        temp_508 = temp_751;
                        if (temp_750)
                        {
                            temp_490 = max(intBitsToFloat(temp_465), temp_748);
                            temp_491 = min((-(temp_749)) + 1.0, temp_466);
                        }
                        temp_752 = floatBitsToInt(temp_490);
                        temp_753 = temp_491;
                        temp_506 = temp_752;
                        temp_507 = temp_753;
                    }
                }
                temp_754 = temp_492;
                temp_755 = temp_493;
                temp_756 = temp_494;
                temp_757 = temp_495;
                temp_758 = temp_496;
                temp_759 = temp_497;
                temp_760 = temp_498;
                temp_761 = temp_499;
                temp_762 = temp_500;
                temp_763 = temp_501;
                temp_764 = temp_502;
                temp_765 = temp_503;
                temp_766 = temp_504;
                temp_767 = temp_505;
                temp_768 = temp_506;
                temp_769 = temp_507;
                temp_770 = temp_508;
                temp_771 = temp_509;
                temp_420 = temp_754;
                temp_279 = temp_755;
                temp_421 = temp_756;
                temp_280 = temp_757;
                temp_422 = temp_758;
                temp_423 = temp_759;
                temp_424 = temp_760;
                temp_425 = temp_761;
                temp_224 = temp_762;
                temp_441 = temp_763;
                temp_442 = temp_764;
                temp_443 = temp_765;
                temp_444 = temp_766;
                temp_445 = temp_767;
                temp_446 = intBitsToFloat(temp_768);
                temp_447 = temp_769;
                temp_448 = temp_770;
                temp_449 = temp_771;
                temp_438 = temp_770;
                temp_439 = temp_771;
                if (temp_475 >= floatBitsToInt(temp_434))
                {
                    temp_772 = true;
                    if (temp_772)
                    {
                        break;
                    }
                }
            }
            while (true);
            temp_772 = false;
            temp_426 = intBitsToFloat(temp_768);
            temp_437 = temp_769;
        }
        temp_773 = temp_426;
        temp_774 = temp_437;
        temp_775 = temp_438;
        temp_776 = temp_439;
        temp_427 = temp_773;
        temp_430 = temp_774;
        temp_431 = temp_775;
        temp_432 = temp_776;
    }
    temp_777 = temp_427;
    temp_778 = temp_430;
    temp_779 = temp_431;
    temp_780 = temp_432;
    temp_781 = 1.0 / (temp_265 + fp_c3.data[40].w);
    temp_782 = 1.0 / (fma(temp_62, fp_c3.data[37].z, fma(temp_63, fp_c3.data[37].x, temp_58 * fp_c3.data[37].y)) + fp_c3.data[37].w);
    temp_783 = texture(fp_t_tcb_32, vec2((temp_263 + fp_c3.data[38].w) * temp_781, (temp_264 + fp_c3.data[39].w) * temp_781)).x;
    temp_784 = texture(fp_t_tcb_30, vec2((temp_261 + fp_c3.data[35].w) * temp_782, (temp_262 + fp_c3.data[36].w) * temp_782)).x;
    temp_785 = (min(max(0, int(trunc(log2(max(temp_62 * fp_c3.data[151].x, 1.0)) * 0.693147182 * fp_c3.data[150].w))), floatBitsToInt(fp_c3.data[149].z) + -1) * floatBitsToInt(fp_c3.data[148].y) + min(max(0, int(trunc(temp_6 * float(floatBitsToInt(fp_c3.data[148].x))))), floatBitsToInt(fp_c3.data[148].x) + -1) * floatBitsToInt(fp_c3.data[149].y) + min(max(0, int(trunc(temp_5 * float(floatBitsToInt(fp_c3.data[149].y))))), floatBitsToInt(fp_c3.data[149].y) + -1)) * floatBitsToInt(fp_c3.data[148].w) + floatBitsToInt(fp_c3.data[148].z) << 2;
    temp_786 = temp_218 * temp_218;
    temp_787 = (-(clamp(fma(clamp(fma(temp_31, temp_228, fma(temp_30, temp_229, temp_59 * temp_230)), 0.0, 1.0), -0.5, 0.5), 0.0, 1.0))) + 1.0;
    temp_788 = temp_787 * temp_778;
    temp_789 = temp_787 * fma(temp_778, 0.800000012, 0.200000003);
    temp_790 = fma((-(temp_269)), temp_93, fma((-(temp_268)), temp_87, (-(temp_267 * temp_89))));
    temp_791 = clamp(0.0 + temp_790, 0.0, 1.0);
    temp_792 = clamp(fma(min(min((-(max(temp_252, temp_777))) + 1.0, 1.0), 1.0), (-(clamp(fma(clamp(((-(temp_62)) + (-(fp_c6.data[61].x))) * fp_c6.data[61].y, 0.0, 1.0) * fp_c3.data[41].x, (-(temp_784)) + 1.0, ((-(temp_783)) + 1.0) * fp_c3.data[41].y), 0.0, 1.0))) + 1.0, fp_c7.data[0].z), 0.0, 1.0) * fp_c7.data[0].y;
    temp_793 = min(int(fp_s0.data[int(uint(temp_785) >> 2)]), floatBitsToInt(fp_c6.data[113].x)) + 1;
    temp_794 = temp_779;
    temp_795 = temp_780;
    if (!(temp_793 > 0))
    {
        temp_796 = 0.0;
        temp_797 = 0.0;
        temp_798 = 0.0;
        temp_799 = 1.0;
        temp_800 = 0.0;
        temp_801 = 0.0;
        temp_802 = 0.0;
        temp_803 = 0.0;
        temp_804 = 0.0;
        temp_805 = 0.0;
    }
    else
    {
        temp_806 = 0;
        temp_807 = 0;
        temp_808 = 0;
        temp_809 = 0;
        temp_810 = 0;
        temp_811 = 0.0;
        temp_812 = 0.0;
        temp_813 = 0.0;
        temp_814 = 0.0;
        temp_815 = 0.0;
        temp_816 = 0.0;
        temp_817 = 0.0;
        temp_818 = 0.0;
        temp_819 = 0.0;
        temp_820 = 0;
        temp_821 = 0;
        temp_822 = 0;
        temp_823 = 0;
        temp_824 = 0;
        temp_825 = 0.0;
        temp_826 = 0.0;
        temp_827 = 0.0;
        temp_828 = 0;
        temp_829 = 0;
        temp_830 = 0.0;
        temp_831 = 0.0;
        temp_832 = 0.0;
        temp_833 = 0.0;
        temp_834 = 0.0;
        temp_835 = 0.0;
        temp_836 = 0.0;
        temp_837 = 0.0;
        temp_838 = 0.0;
        temp_839 = 0.0;
        temp_840 = 0.0;
        temp_841 = 0.0;
        temp_842 = 0.0;
        temp_843 = 0.0;
        temp_844 = 0.0;
        temp_845 = 0.0;
        temp_846 = 1.0;
        do
        {
            temp_847 = temp_806;
            temp_848 = temp_807;
            temp_849 = temp_808;
            temp_850 = temp_809;
            temp_851 = temp_810;
            temp_852 = temp_811;
            temp_853 = temp_812;
            temp_854 = temp_813;
            temp_855 = temp_814;
            temp_856 = temp_815;
            temp_857 = temp_816;
            temp_858 = temp_817;
            temp_859 = temp_818;
            temp_860 = temp_819;
            temp_861 = temp_820;
            temp_862 = temp_821;
            temp_863 = temp_822;
            temp_864 = temp_823;
            temp_865 = temp_824;
            temp_866 = temp_825;
            temp_867 = temp_826;
            temp_868 = temp_827;
            temp_869 = temp_828;
            temp_870 = temp_829;
            temp_871 = temp_830;
            temp_872 = temp_831;
            temp_873 = temp_832;
            temp_874 = temp_833;
            temp_875 = temp_834;
            temp_876 = temp_835;
            temp_877 = temp_281;
            temp_878 = temp_794;
            temp_879 = temp_836;
            temp_880 = temp_795;
            temp_881 = temp_837;
            temp_882 = temp_838;
            temp_883 = temp_839;
            temp_884 = temp_840;
            temp_885 = temp_841;
            temp_886 = temp_842;
            temp_887 = temp_843;
            temp_888 = temp_844;
            temp_889 = temp_845;
            temp_890 = floatBitsToInt(temp_846);
            temp_891 = temp_847 != 0;
            temp_892 = intBitsToFloat(temp_862);
            temp_893 = intBitsToFloat(temp_861);
            temp_894 = intBitsToFloat(temp_862);
            temp_895 = intBitsToFloat(temp_863);
            temp_896 = intBitsToFloat(temp_864);
            temp_897 = intBitsToFloat(temp_865);
            temp_898 = intBitsToFloat(temp_850);
            temp_899 = temp_849;
            temp_900 = intBitsToFloat(temp_851);
            temp_901 = intBitsToFloat(temp_848);
            temp_902 = temp_866;
            temp_903 = temp_867;
            temp_904 = temp_868;
            temp_905 = temp_869;
            temp_906 = temp_870;
            temp_907 = intBitsToFloat(temp_862);
            temp_908 = intBitsToFloat(temp_861);
            temp_909 = temp_871;
            temp_910 = intBitsToFloat(temp_863);
            temp_911 = intBitsToFloat(temp_864);
            temp_912 = intBitsToFloat(temp_865);
            temp_913 = temp_890;
            temp_914 = temp_852;
            temp_915 = temp_853;
            temp_916 = temp_854;
            temp_917 = temp_855;
            temp_918 = temp_856;
            temp_919 = temp_857;
            temp_920 = temp_858;
            temp_921 = temp_859;
            temp_922 = temp_860;
            temp_923 = temp_861;
            temp_924 = temp_862;
            temp_925 = temp_863;
            temp_926 = temp_864;
            temp_927 = temp_865;
            temp_928 = temp_866;
            temp_929 = temp_867;
            temp_930 = temp_868;
            temp_931 = intBitsToFloat(temp_869);
            temp_932 = intBitsToFloat(temp_870);
            temp_933 = temp_871;
            temp_934 = temp_872;
            temp_935 = temp_873;
            temp_936 = temp_874;
            temp_937 = temp_875;
            temp_938 = temp_876;
            temp_939 = temp_879;
            temp_940 = temp_890;
            temp_941 = temp_877;
            temp_942 = temp_878;
            temp_943 = temp_880;
            temp_944 = temp_881;
            temp_945 = temp_882;
            temp_946 = temp_883;
            temp_947 = temp_884;
            temp_948 = temp_885;
            temp_949 = temp_886;
            temp_950 = temp_887;
            temp_951 = temp_888;
            temp_952 = temp_889;
            if (!temp_891)
            {
                temp_953 = (-(temp_268)) + (-(fp_c6.data[23].y));
                temp_954 = (-(temp_267)) + (-(fp_c6.data[23].x));
                temp_955 = (-(temp_269)) + (-(fp_c6.data[23].z));
                temp_956 = fma(temp_93, (-(fp_c6.data[23].z)), fma(temp_89, (-(fp_c6.data[23].x)), temp_87 * (-(fp_c6.data[23].y))));
                temp_957 = inversesqrt(fma(temp_955, temp_955, fma(temp_954, temp_954, temp_953 * temp_953)));
                temp_958 = temp_953 * temp_957;
                temp_959 = temp_954 * temp_957;
                temp_960 = temp_955 * temp_957;
                temp_914 = fp_c6.data[4].y;
                temp_915 = fp_c6.data[4].z;
                temp_916 = 1.0;
                temp_917 = clamp(fma(temp_960, (-(fp_c6.data[23].z)), fma(temp_959, (-(fp_c6.data[23].x)), temp_958 * (-(fp_c6.data[23].y)))), 0.0, 1.0);
                temp_918 = temp_140;
                temp_919 = temp_139;
                temp_920 = clamp(0.0 + temp_956, 0.0, 1.0);
                temp_921 = temp_791;
                temp_922 = temp_792;
                temp_961 = 1;
                temp_934 = fp_c6.data[4].x;
                temp_935 = temp_956;
                temp_936 = clamp(fma(temp_93, temp_960, fma(temp_89, temp_959, temp_87 * temp_958)), 0.0, 1.0);
                temp_937 = temp_138;
                temp_938 = 1.0;
                temp_939 = 0.0;
                temp_962 = intBitsToFloat(temp_848);
                temp_963 = intBitsToFloat(temp_849);
                temp_964 = intBitsToFloat(temp_850);
                temp_965 = intBitsToFloat(temp_851);
            }
            else
            {
                temp_966 = uintBitsToFloat(fp_s0.data[int(uint(int(fp_s0.data[int(uint(temp_785 + 4) >> 2)]) + 0x3FFFFFFF + temp_847 + floatBitsToInt(fp_c3.data[149].x) << 2) >> 2)]);
                temp_967 = uintBitsToFloat(fp_s1.data[int(uint(floatBitsToInt(temp_966) * 96 + 16) >> 2)]);
                temp_968 = floatBitsToInt(temp_967);
                if (!(floatBitsToInt(temp_967) != 5))
                {
                    temp_961 = 0;
                    temp_962 = intBitsToFloat(temp_848);
                    temp_963 = intBitsToFloat(temp_849);
                    temp_964 = intBitsToFloat(temp_850);
                    temp_965 = intBitsToFloat(temp_851);
                }
                else
                {
                    temp_969 = floatBitsToInt(temp_966) * 96 + 32;
                    temp_970 = temp_969 + 16;
                    temp_971 = temp_969 + 32;
                    temp_972 = temp_969 + 48;
                    temp_973 = uintBitsToFloat(fp_s1.data[int(uint(temp_969 + 64 + 4) >> 2)]);
                    temp_974 = uintBitsToFloat(fp_s1.data[int(uint(temp_969) >> 2)]);
                    temp_975 = uintBitsToFloat(fp_s1.data[int(uint(temp_969 + 4) >> 2)]);
                    temp_976 = uintBitsToFloat(fp_s1.data[int(uint(temp_969 + 8) >> 2)]);
                    temp_977 = uintBitsToFloat(fp_s1.data[int(uint(temp_969 + 12) >> 2)]);
                    temp_978 = uintBitsToFloat(fp_s1.data[int(uint(temp_970) >> 2)]);
                    temp_979 = uintBitsToFloat(fp_s1.data[int(uint(temp_970 + 4) >> 2)]);
                    temp_980 = uintBitsToFloat(fp_s1.data[int(uint(temp_970 + 8) >> 2)]);
                    temp_981 = uintBitsToFloat(fp_s1.data[int(uint(temp_970 + 12) >> 2)]);
                    temp_982 = uintBitsToFloat(fp_s1.data[int(uint(temp_971) >> 2)]);
                    temp_983 = uintBitsToFloat(fp_s1.data[int(uint(temp_971 + 4) >> 2)]);
                    temp_984 = uintBitsToFloat(fp_s1.data[int(uint(temp_971 + 8) >> 2)]);
                    temp_985 = uintBitsToFloat(fp_s1.data[int(uint(temp_971 + 12) >> 2)]);
                    temp_986 = temp_981;
                    temp_987 = temp_985;
                    if (!(floatBitsToInt(temp_967) != 0))
                    {
                        temp_988 = temp_8 + (-(temp_979));
                        temp_989 = temp_9 + (-(temp_978));
                        temp_990 = temp_10 + (-(temp_980));
                        temp_991 = fma(temp_990, temp_990, fma(temp_989, temp_989, temp_988 * temp_988));
                        temp_992 = temp_988 * inversesqrt(temp_991);
                        temp_993 = temp_989 * inversesqrt(temp_991);
                        temp_994 = temp_990 * inversesqrt(temp_991);
                        temp_995 = (-(temp_268)) + (-(temp_992));
                        temp_996 = (-(temp_267)) + (-(temp_993));
                        temp_997 = (-(temp_269)) + (-(temp_994));
                        temp_998 = fma(temp_93, (-(temp_994)), fma(temp_89, (-(temp_993)), temp_87 * (-(temp_992))));
                        temp_999 = inversesqrt(fma(temp_997, temp_997, fma(temp_996, temp_996, temp_995 * temp_995)));
                        temp_1000 = temp_977 * sqrt(temp_991) * (temp_977 * sqrt(temp_991));
                        temp_1001 = temp_995 * temp_999;
                        temp_1002 = temp_996 * temp_999;
                        temp_1003 = temp_997 * temp_999;
                        temp_1004 = clamp(fma((-(temp_1000)), temp_1000, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1000)), temp_1000, 1.0), 0.0, 1.0) * (1.0 / fma(temp_984, temp_991, fma(temp_983, sqrt(temp_991), temp_982)));
                        temp_1005 = clamp(fma(temp_93, temp_1003, fma(temp_89, temp_1002, temp_87 * temp_1001)), 0.0, 1.0);
                        temp_1006 = clamp(fma((-(temp_994)), temp_1003, fma((-(temp_993)), temp_1002, temp_992 * (-(temp_1001)))), 0.0, 1.0);
                        temp_1007 = 1;
                        temp_893 = temp_791;
                        temp_894 = temp_1004;
                        temp_895 = temp_1005;
                        temp_896 = temp_1006;
                        temp_897 = temp_1004;
                        temp_898 = temp_992;
                        temp_899 = floatBitsToInt(temp_993);
                        temp_900 = temp_994;
                        temp_901 = temp_974;
                        temp_902 = temp_975;
                        temp_903 = temp_976;
                        temp_904 = 1.0;
                        temp_905 = 0;
                        temp_906 = floatBitsToInt(temp_998);
                        temp_907 = temp_1004;
                        temp_908 = temp_791;
                        temp_909 = clamp(0.0 + temp_998, 0.0, 1.0);
                        temp_910 = temp_1005;
                        temp_911 = temp_1006;
                        temp_912 = temp_1004;
                    }
                    else if (!(floatBitsToInt(temp_967) != 1))
                    {
                        temp_1008 = temp_8 + (-(temp_979));
                        temp_1009 = temp_9 + (-(temp_978));
                        temp_1010 = temp_10 + (-(temp_980));
                        temp_1011 = fma(temp_1010, temp_1010, fma(temp_1009, temp_1009, temp_1008 * temp_1008));
                        temp_1012 = temp_1008 * inversesqrt(temp_1011);
                        temp_1013 = temp_1009 * inversesqrt(temp_1011);
                        temp_1014 = temp_1010 * inversesqrt(temp_1011);
                        temp_1015 = (-(temp_268)) + (-(temp_1012));
                        temp_1016 = (-(temp_267)) + (-(temp_1013));
                        temp_1017 = (-(temp_269)) + (-(temp_1014));
                        temp_1018 = clamp(sqrt(temp_1011) * (1.0 / temp_973), 0.0, 1.0);
                        temp_1019 = fma(uintBitsToFloat(fp_s1.data[int(uint(temp_972 + 8) >> 2)]), temp_1014, fma(uintBitsToFloat(fp_s1.data[int(uint(temp_972) >> 2)]), temp_1013, uintBitsToFloat(fp_s1.data[int(uint(temp_972 + 4) >> 2)]) * temp_1012));
                        temp_1020 = temp_1018 * temp_1018;
                        temp_1021 = !(temp_1019 < temp_985);
                        temp_1022 = inversesqrt(fma(temp_1017, temp_1017, fma(temp_1016, temp_1016, temp_1015 * temp_1015)));
                        temp_1023 = temp_1015 * temp_1022;
                        temp_1024 = temp_1015;
                        temp_1025 = temp_1019;
                        temp_898 = temp_1012;
                        temp_899 = floatBitsToInt(temp_1013);
                        temp_900 = temp_1014;
                        if (!temp_1021)
                        {
                            temp_1024 = 0.0;
                        }
                        temp_1026 = temp_1024;
                        temp_1027 = temp_1026;
                        temp_1028 = temp_1026;
                        if (!(!temp_1021))
                        {
                            temp_1029 = !(temp_981 < temp_1019);
                            if (temp_1029)
                            {
                                temp_986 = temp_981 + (-(temp_985));
                                temp_987 = (-(temp_985)) + temp_1019;
                            }
                            temp_1030 = temp_986;
                            temp_1031 = temp_987;
                            temp_1032 = temp_1026;
                            temp_1033 = temp_1031;
                            if (temp_1029)
                            {
                                temp_1032 = 1.0 / temp_1030;
                            }
                            temp_1034 = temp_1032;
                            if (temp_1029)
                            {
                                temp_1027 = temp_1034;
                            }
                            temp_1035 = temp_1027;
                            temp_1036 = temp_1035;
                            if (temp_1029)
                            {
                                temp_1033 = clamp(temp_1031 * temp_1035, 0.0, 1.0);
                            }
                            temp_1037 = temp_1033;
                            if (!temp_1029)
                            {
                                temp_1036 = 1.0;
                            }
                            temp_1038 = temp_1036;
                            temp_1039 = temp_1019;
                            temp_1040 = temp_1038;
                            if (temp_1029)
                            {
                                temp_1039 = log2(abs(temp_1037));
                            }
                            temp_1041 = temp_1039;
                            if (temp_1029)
                            {
                                temp_1025 = temp_1041;
                            }
                            temp_1042 = temp_1025;
                            temp_1043 = temp_1042;
                            if (temp_1029)
                            {
                                temp_1043 = uintBitsToFloat(fp_s1.data[int(uint(temp_972 + 12) >> 2)]) * temp_1042;
                            }
                            temp_1044 = temp_1043;
                            temp_1045 = temp_1038;
                            if (temp_1029)
                            {
                                temp_1045 = exp2(temp_1044);
                            }
                            temp_1046 = temp_1045;
                            if (temp_1029)
                            {
                                temp_1040 = temp_1046;
                            }
                            temp_1047 = temp_1040;
                            temp_1028 = temp_1047;
                        }
                        temp_1048 = temp_1028;
                        temp_1049 = temp_1048 > 0.0;
                        temp_1050 = temp_1016 * temp_1022;
                        temp_1051 = temp_1017 * temp_1022;
                        temp_1052 = clamp(fma(temp_93, temp_1051, fma(temp_89, temp_1050, temp_87 * temp_1023)), 0.0, 1.0);
                        temp_1053 = clamp(fma((-(temp_1014)), temp_1051, fma((-(temp_1013)), temp_1050, temp_1012 * (-(temp_1023)))), 0.0, 1.0);
                        temp_895 = temp_1052;
                        temp_896 = temp_1053;
                        temp_901 = temp_974;
                        temp_902 = temp_975;
                        temp_903 = temp_976;
                        temp_910 = temp_1052;
                        temp_911 = temp_1053;
                        if (!temp_1049)
                        {
                            temp_892 = 0.0;
                        }
                        temp_1054 = temp_892;
                        temp_1055 = temp_1054;
                        if (!(!temp_1049))
                        {
                            temp_1056 = temp_977 * sqrt(temp_1011) * (temp_977 * sqrt(temp_1011));
                            temp_1055 = clamp(fma((-(temp_1056)), temp_1056, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1056)), temp_1056, 1.0), 0.0, 1.0) * (1.0 / fma(temp_984, temp_1011, fma(temp_983, sqrt(temp_1011), temp_982))) * temp_1048;
                        }
                        temp_1057 = temp_1055;
                        temp_1058 = (temp_973 != 0.0 ? temp_1020 * (temp_1020 * temp_1020) * fma(temp_1018, -6.0, 7.0) : 1.0) * temp_1057;
                        temp_1059 = fma(temp_93, (-(temp_1014)), fma(temp_89, (-(temp_1013)), temp_87 * (-(temp_1012))));
                        temp_1007 = 1;
                        temp_893 = temp_791;
                        temp_894 = temp_1058;
                        temp_897 = temp_1058;
                        temp_904 = 1.0;
                        temp_905 = 0;
                        temp_906 = floatBitsToInt(temp_1059);
                        temp_907 = temp_1058;
                        temp_908 = temp_791;
                        temp_909 = clamp(0.0 + temp_1059, 0.0, 1.0);
                        temp_912 = temp_1058;
                    }
                    else if (!(floatBitsToInt(temp_967) != 2))
                    {
                        temp_1060 = temp_8 + (-(temp_979));
                        temp_1061 = temp_9 + (-(temp_978));
                        temp_1062 = temp_10 + (-(temp_980));
                        temp_1063 = temp_790 * 2.0;
                        temp_1064 = fma(temp_1062, temp_1062, fma(temp_1061, temp_1061, temp_1060 * temp_1060));
                        temp_1065 = fma(temp_89, temp_1063, temp_267);
                        temp_1066 = temp_1061 * inversesqrt(temp_1064);
                        temp_1067 = temp_1060 * inversesqrt(temp_1064);
                        temp_1068 = temp_1062 * inversesqrt(temp_1064);
                        temp_1069 = fma(temp_87, temp_1063, temp_268);
                        temp_1070 = fma(temp_93, temp_1063, temp_269);
                        temp_1071 = sqrt(temp_1064) * temp_1066;
                        temp_1072 = sqrt(temp_1064) * temp_1067;
                        temp_1073 = sqrt(temp_1064) * temp_1068;
                        temp_1074 = fma((-(temp_1073)), temp_1070, fma((-(temp_1072)), temp_1069, (-(temp_1071 * temp_1065))));
                        temp_1075 = fma(temp_1069, temp_1074, temp_1072);
                        temp_1076 = fma(temp_1065, temp_1074, temp_1071);
                        temp_1077 = fma(temp_1070, temp_1074, temp_1073);
                        temp_1078 = fma(temp_93, (-(temp_1068)), fma(temp_89, (-(temp_1066)), temp_87 * (-(temp_1067))));
                        temp_1079 = max((-(abs(temp_1078))) + 1.0, 9.99999997E-07);
                        temp_1080 = temp_981 * sqrt(temp_1064);
                        temp_1081 = max(temp_1080, 1.0);
                        temp_1082 = temp_977 * sqrt(temp_1064) * (temp_977 * sqrt(temp_1064));
                        temp_1083 = clamp(0.0 + 1.0 / (temp_981 * sqrt(fma(temp_1077, temp_1077, fma(temp_1076, temp_1076, temp_1075 * temp_1075)))), 0.0, 1.0);
                        temp_1084 = temp_1081 * temp_1081;
                        temp_1085 = fma(temp_1075, temp_1083, (-(temp_1072)));
                        temp_1086 = fma(temp_1076, temp_1083, (-(temp_1071)));
                        temp_1087 = fma(temp_1077, temp_1083, (-(temp_1073)));
                        temp_1088 = inversesqrt(fma(temp_1087, temp_1087, fma(temp_1086, temp_1086, temp_1085 * temp_1085)));
                        temp_1089 = clamp(fma((-(temp_1082)), temp_1082, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1082)), temp_1082, 1.0), 0.0, 1.0) * (1.0 / temp_1084);
                        temp_1090 = temp_1085 * temp_1088;
                        temp_1091 = temp_1086 * temp_1088;
                        temp_1092 = temp_1087 * temp_1088;
                        temp_1093 = (-(temp_268)) + temp_1090;
                        temp_1094 = (-(temp_267)) + temp_1091;
                        temp_1095 = (-(temp_269)) + temp_1092;
                        temp_1096 = inversesqrt(fma(temp_1095, temp_1095, fma(temp_1094, temp_1094, temp_1093 * temp_1093)));
                        temp_1097 = temp_1093 * temp_1096;
                        temp_1098 = temp_1094 * temp_1096;
                        temp_1099 = temp_1095 * temp_1096;
                        temp_1100 = clamp(fma(temp_1092, temp_1099, fma(temp_1091, temp_1098, temp_1090 * temp_1097)), 0.0, 1.0);
                        temp_1101 = clamp(fma(temp_93, temp_1099, fma(temp_89, temp_1098, temp_87 * temp_1097)), 0.0, 1.0);
                        temp_1102 = temp_786 * (1.0 / clamp(fma(1.0 / temp_1080, 0.333333343, temp_786), 0.0, 1.0)) * (temp_786 * (1.0 / clamp(fma(1.0 / temp_1080, 0.333333343, temp_786), 0.0, 1.0))) * temp_1089;
                        temp_1007 = 1;
                        temp_893 = temp_791;
                        temp_894 = temp_1089;
                        temp_895 = temp_1101;
                        temp_896 = temp_1100;
                        temp_897 = temp_1102;
                        temp_898 = temp_1067;
                        temp_899 = floatBitsToInt(temp_1066);
                        temp_900 = temp_1068;
                        temp_901 = temp_974;
                        temp_902 = temp_975;
                        temp_903 = temp_976;
                        temp_904 = 1.0;
                        temp_905 = floatBitsToInt(temp_1084 * (temp_1079 * ((-(sqrt((-(exp2(1.0 / temp_1079 * -3.14159274 * log2(abs(temp_1081))))) + 1.0))) + 1.0) * 0.5));
                        temp_906 = floatBitsToInt(temp_1078);
                        temp_907 = temp_1089;
                        temp_908 = temp_791;
                        temp_909 = clamp(fma(temp_93, temp_1092, fma(temp_89, temp_1091, temp_87 * temp_1090)), 0.0, 1.0);
                        temp_910 = temp_1101;
                        temp_911 = temp_1100;
                        temp_912 = temp_1102;
                    }
                    else
                    {
                        temp_1103 = uint((int(min(uint(floatBitsToInt(temp_967) + -100), 4u)) << 2) + 32) >> 2;
                        temp_1104 = fp_c1.data[int(temp_1103 >> 2)][int(temp_1103) & 3];
                        if (!(floatBitsToInt(temp_1104) == 0x7050))
                        {
                            temp_1105 = floatBitsToInt(temp_1104) == 0x7620;
                            if (!temp_1105)
                            {
                                temp_1106 = true;
                            }
                        }
                        if (!temp_1105)
                        {
                            if (!temp_1106)
                            {
                                temp_1107 = temp_8 + (-(temp_979));
                                temp_1108 = temp_9 + (-(temp_978));
                                temp_1109 = temp_10 + (-(temp_980));
                                temp_1110 = temp_790 * 2.0;
                                temp_1111 = fma(temp_89, temp_1110, temp_267);
                                temp_1112 = fma(temp_87, temp_1110, temp_268);
                                temp_1113 = fma(temp_1109, temp_1109, fma(temp_1108, temp_1108, temp_1107 * temp_1107));
                                temp_1114 = temp_1108 * inversesqrt(temp_1113);
                                temp_1115 = temp_1107 * inversesqrt(temp_1113);
                                temp_1116 = temp_1109 * inversesqrt(temp_1113);
                                temp_1117 = fma(temp_93, temp_1110, temp_269);
                                temp_1118 = sqrt(temp_1113) * temp_1114;
                                temp_1119 = sqrt(temp_1113) * temp_1115;
                                temp_1120 = sqrt(temp_1113) * temp_1116;
                                temp_1121 = fma((-(temp_1120)), temp_1117, fma((-(temp_1119)), temp_1112, (-(temp_1118 * temp_1111))));
                                temp_1122 = fma(temp_1112, temp_1121, temp_1119);
                                temp_1123 = fma(temp_1111, temp_1121, temp_1118);
                                temp_1124 = fma(temp_1117, temp_1121, temp_1120);
                                temp_1125 = 1.0 / fma(max((-(temp_973)) + sqrt(temp_1113), 0.00100000005), max((-(temp_973)) + sqrt(temp_1113), 0.00100000005), 1.0);
                                temp_1126 = temp_977 * sqrt(temp_1113) * (temp_977 * sqrt(temp_1113));
                                temp_1127 = clamp(fma((-(temp_1126)), temp_1126, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1126)), temp_1126, 1.0), 0.0, 1.0);
                                temp_1128 = temp_1127 * temp_1125;
                                temp_1129 = clamp(0.0 + 1.0 / (temp_981 * sqrt(fma(temp_1124, temp_1124, fma(temp_1123, temp_1123, temp_1122 * temp_1122)))), 0.0, 1.0);
                                temp_1130 = fma(temp_1122, temp_1129, (-(temp_1119)));
                                temp_1131 = fma(temp_1123, temp_1129, (-(temp_1118)));
                                temp_1132 = fma(temp_1124, temp_1129, (-(temp_1120)));
                                temp_1133 = inversesqrt(fma(temp_1132, temp_1132, fma(temp_1131, temp_1131, temp_1130 * temp_1130)));
                                temp_1134 = temp_1130 * temp_1133;
                                temp_1135 = temp_1131 * temp_1133;
                                temp_1136 = temp_1132 * temp_1133;
                                temp_1137 = (-(temp_268)) + temp_1134;
                                temp_1138 = (-(temp_267)) + temp_1135;
                                temp_1139 = (-(temp_269)) + temp_1136;
                                temp_1140 = inversesqrt(fma(temp_1139, temp_1139, fma(temp_1138, temp_1138, temp_1137 * temp_1137)));
                                temp_1141 = temp_1127 * (temp_786 * (1.0 / clamp(fma(1.0 / (temp_981 * sqrt(temp_1113)), 0.333333343, temp_786), 0.0, 1.0)) * (temp_786 * (1.0 / clamp(fma(1.0 / (temp_981 * sqrt(temp_1113)), 0.333333343, temp_786), 0.0, 1.0))) * (fma(clamp(fma(temp_218, 2.12765956, -0.0638297871), 0.0, 1.0), 0.670000017, 0.0299999993) * temp_1125));
                                temp_1142 = temp_1137 * temp_1140;
                                temp_1143 = temp_1138 * temp_1140;
                                temp_1144 = temp_1139 * temp_1140;
                                temp_1145 = clamp(fma(temp_1136, temp_1144, fma(temp_1135, temp_1143, temp_1134 * temp_1142)), 0.0, 1.0);
                                temp_1146 = clamp(fma(temp_93, temp_1144, fma(temp_89, temp_1143, temp_87 * temp_1142)), 0.0, 1.0);
                                temp_1007 = 1;
                                temp_893 = temp_791;
                                temp_894 = temp_1128;
                                temp_895 = temp_1146;
                                temp_896 = temp_1145;
                                temp_897 = temp_1141;
                                temp_898 = temp_1115;
                                temp_899 = floatBitsToInt(temp_1114);
                                temp_900 = temp_1116;
                                temp_901 = temp_974;
                                temp_902 = temp_975;
                                temp_903 = temp_976;
                                temp_904 = 1.0;
                                temp_905 = 0;
                                temp_906 = floatBitsToInt(fma(temp_93, (-(temp_1116)), fma(temp_89, (-(temp_1114)), temp_87 * (-(temp_1115)))));
                                temp_907 = temp_1128;
                                temp_908 = temp_791;
                                temp_909 = clamp(fma(temp_93, temp_1136, fma(temp_89, temp_1135, temp_87 * temp_1134)), 0.0, 1.0);
                                temp_910 = temp_1146;
                                temp_911 = temp_1145;
                                temp_912 = temp_1141;
                            }
                        }
                        if (false || temp_1106 || temp_1105)
                        {
                            if (!temp_1106 || temp_1105)
                            {
                                temp_1105 = false;
                                temp_1147 = abs(-0.0 + unpackHalf2x16(floatBitsToUint(temp_977)).y + fma(temp_10, -0.0 + unpackHalf2x16(floatBitsToUint(temp_977)).x, fma(temp_9, -0.0 + unpackHalf2x16(floatBitsToUint(temp_976)).x, temp_8 * (-0.0 + unpackHalf2x16(floatBitsToUint(temp_976)).y)))) * 2.0;
                                temp_1148 = abs(-0.0 + unpackHalf2x16(floatBitsToUint(temp_979)).y + fma(temp_10, -0.0 + unpackHalf2x16(floatBitsToUint(temp_979)).x, fma(temp_9, -0.0 + unpackHalf2x16(floatBitsToUint(temp_978)).x, temp_8 * (-0.0 + unpackHalf2x16(floatBitsToUint(temp_978)).y)))) * 2.0;
                                temp_1149 = abs(-0.0 + unpackHalf2x16(floatBitsToUint(temp_975)).y + fma(temp_10, -0.0 + unpackHalf2x16(floatBitsToUint(temp_975)).x, fma(temp_9, -0.0 + unpackHalf2x16(floatBitsToUint(temp_974)).x, temp_8 * (-0.0 + unpackHalf2x16(floatBitsToUint(temp_974)).y)))) * 2.0;
                            }
                            if (!(temp_1149 <= 1.0 && !(!(temp_1147 <= 1.0)) && temp_1148 <= 1.0) && !temp_1106)
                            {
                                temp_1007 = 0;
                                temp_893 = 0.0;
                                temp_894 = 0.0;
                                temp_895 = 0.0;
                                temp_896 = 0.0;
                                temp_897 = 0.0;
                                temp_898 = 0.0;
                                temp_899 = 0;
                                temp_900 = 0.0;
                                temp_901 = 0.0;
                                temp_902 = 0.0;
                                temp_903 = 0.0;
                                temp_904 = 0.0;
                                temp_905 = 0;
                                temp_906 = 0;
                                temp_907 = 0.0;
                                temp_908 = 0.0;
                                temp_909 = 0.0;
                                temp_910 = 0.0;
                                temp_911 = 0.0;
                                temp_912 = 0.0;
                            }
                            else
                            {
                                if (!temp_1106)
                                {
                                    temp_1150 = float(int(floatBitsToUint(temp_980) >> 8) & 255);
                                    temp_1151 = float(floatBitsToInt(temp_980) & 255);
                                    temp_1152 = float(int(floatBitsToUint(temp_980) >> 16) & 255);
                                    temp_1007 = 0;
                                    temp_893 = 0.0;
                                    temp_894 = 0.0;
                                    temp_895 = 0.0;
                                    temp_896 = 0.0;
                                    temp_897 = 0.0;
                                    temp_898 = 0.0;
                                    temp_899 = 0;
                                    temp_900 = 0.0;
                                    temp_901 = 0.0;
                                    temp_902 = 0.0;
                                    temp_903 = 0.0;
                                    temp_904 = 0.0;
                                    temp_905 = 0;
                                    temp_906 = 0;
                                    temp_907 = 0.0;
                                    temp_908 = 0.0;
                                    temp_909 = 0.0;
                                    temp_910 = 0.0;
                                    temp_911 = 0.0;
                                    temp_912 = 0.0;
                                    temp_913 = floatBitsToInt(fma(clamp(0.0 + sqrt(fma(clamp(fma(temp_1152, -0.00392156886, temp_1148) * (1.0 / (((-(temp_1152)) + float(int(floatBitsToUint(temp_981) >> 16) & 255)) * 0.00392156886)), 0.0, 1.0), clamp(fma(temp_1152, -0.00392156886, temp_1148) * (1.0 / (((-(temp_1152)) + float(int(floatBitsToUint(temp_981) >> 16) & 255)) * 0.00392156886)), 0.0, 1.0), fma(clamp(fma(temp_1151, -0.00392156886, temp_1149) * (1.0 / (((-(temp_1151)) + float(floatBitsToInt(temp_981) & 255)) * 0.00392156886)), 0.0, 1.0), clamp(fma(temp_1151, -0.00392156886, temp_1149) * (1.0 / (((-(temp_1151)) + float(floatBitsToInt(temp_981) & 255)) * 0.00392156886)), 0.0, 1.0), clamp(fma(temp_1150, -0.00392156886, temp_1147) * (1.0 / (((-(temp_1150)) + float(int(floatBitsToUint(temp_981) >> 8) & 255)) * 0.00392156886)), 0.0, 1.0) * clamp(fma(temp_1150, -0.00392156886, temp_1147) * (1.0 / (((-(temp_1150)) + float(int(floatBitsToUint(temp_981) >> 8) & 255)) * 0.00392156886)), 0.0, 1.0)))), 0.0, 1.0), (-(temp_982)) + 1.0, temp_982));
                                }
                                if (false || temp_1106)
                                {
                                    temp_1106 = false;
                                    temp_1153 = floatBitsToInt(temp_967) != 103;
                                    if (temp_1153)
                                    {
                                        temp_968 = 0;
                                    }
                                    temp_1154 = temp_968;
                                    temp_1007 = temp_1154;
                                    if (!temp_1153)
                                    {
                                        temp_1155 = temp_8 + (-(temp_979));
                                        temp_1156 = temp_9 + (-(temp_978));
                                        temp_1157 = temp_10 + (-(temp_980));
                                        temp_1158 = inversesqrt(fma(temp_1157, temp_1157, fma(temp_1156, temp_1156, temp_1155 * temp_1155)));
                                        temp_1159 = clamp(fma(temp_984, temp_1157, fma(temp_982, temp_1156, temp_983 * temp_1155)) * (1.0 / temp_985), 0.0, 1.0);
                                        temp_1160 = (-(temp_8)) + fma(temp_983, temp_1159, temp_979);
                                        temp_1161 = temp_1155 * temp_1158;
                                        temp_1162 = temp_1156 * temp_1158;
                                        temp_1163 = (-(temp_9)) + fma(temp_982, temp_1159, temp_978);
                                        temp_1164 = (-(temp_268)) + (-(temp_1161));
                                        temp_1165 = temp_1157 * temp_1158;
                                        temp_1166 = (-(temp_267)) + (-(temp_1162));
                                        temp_1167 = (-(temp_10)) + fma(temp_984, temp_1159, temp_980);
                                        temp_1168 = (-(temp_269)) + (-(temp_1165));
                                        temp_1169 = max(fma(temp_1167, temp_1167, fma(temp_1163, temp_1163, temp_1160 * temp_1160)), 9.99999975E-05);
                                        temp_1170 = inversesqrt(fma(temp_1168, temp_1168, fma(temp_1166, temp_1166, temp_1164 * temp_1164)));
                                        temp_1171 = temp_1164 * temp_1170;
                                        temp_1172 = temp_1166 * temp_1170;
                                        temp_1173 = temp_1168 * temp_1170;
                                        temp_1174 = temp_977 * sqrt(temp_1169) * (temp_977 * sqrt(temp_1169));
                                        temp_1175 = clamp(fma(temp_93, temp_1173, fma(temp_89, temp_1172, temp_87 * temp_1171)), 0.0, 1.0);
                                        temp_1176 = clamp(fma((-(temp_1165)), temp_1173, fma((-(temp_1162)), temp_1172, temp_1161 * (-(temp_1171)))), 0.0, 1.0);
                                        temp_1177 = inversesqrt(temp_1169) * inversesqrt(temp_1169) * (clamp(fma((-(temp_1174)), temp_1174, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1174)), temp_1174, 1.0), 0.0, 1.0));
                                        temp_1007 = 1;
                                        temp_893 = temp_791;
                                        temp_894 = temp_1177;
                                        temp_895 = temp_1175;
                                        temp_896 = temp_1176;
                                        temp_897 = 0.0;
                                        temp_898 = temp_1161;
                                        temp_899 = floatBitsToInt(temp_1162);
                                        temp_900 = temp_1165;
                                        temp_901 = temp_974;
                                        temp_902 = temp_975;
                                        temp_903 = temp_976;
                                        temp_904 = 1.0;
                                        temp_905 = 0;
                                        temp_906 = floatBitsToInt(fma(temp_93, temp_1167 * inversesqrt(temp_1169), fma(temp_89, temp_1163 * inversesqrt(temp_1169), temp_87 * (temp_1160 * inversesqrt(temp_1169)))));
                                        temp_907 = temp_1177;
                                        temp_908 = temp_791;
                                        temp_909 = clamp(fma(temp_93, (-(temp_1165)), fma(temp_89, (-(temp_1162)), temp_87 * (-(temp_1161)))), 0.0, 1.0);
                                        temp_910 = temp_1175;
                                        temp_911 = temp_1176;
                                        temp_912 = 0.0;
                                    }
                                }
                            }
                        }
                    }
                    temp_1178 = temp_1007;
                    temp_1179 = floatBitsToInt(temp_893);
                    temp_1180 = floatBitsToInt(temp_894);
                    temp_1181 = floatBitsToInt(temp_895);
                    temp_1182 = floatBitsToInt(temp_896);
                    temp_1183 = floatBitsToInt(temp_897);
                    temp_1184 = temp_898;
                    temp_1185 = temp_899;
                    temp_1186 = temp_900;
                    temp_1187 = temp_901;
                    temp_1188 = temp_902;
                    temp_1189 = temp_903;
                    temp_1190 = temp_904;
                    temp_1191 = temp_905;
                    temp_1192 = temp_906;
                    temp_1193 = temp_907;
                    temp_1194 = temp_908;
                    temp_1195 = temp_909;
                    temp_1196 = temp_910;
                    temp_1197 = temp_911;
                    temp_1198 = temp_912;
                    temp_1199 = temp_913;
                    temp_914 = fma(temp_1186, fp_c3.data[1].z, fma(intBitsToFloat(temp_1185), fp_c3.data[1].x, temp_1184 * fp_c3.data[1].y));
                    temp_915 = fma(temp_1186, fp_c3.data[2].z, fma(intBitsToFloat(temp_1185), fp_c3.data[2].x, temp_1184 * fp_c3.data[2].y));
                    temp_916 = temp_1198;
                    temp_917 = temp_1197;
                    temp_918 = temp_1189;
                    temp_919 = temp_1188;
                    temp_920 = temp_1195;
                    temp_921 = temp_1194;
                    temp_922 = temp_1190;
                    temp_923 = temp_1179;
                    temp_924 = temp_1180;
                    temp_925 = temp_1181;
                    temp_926 = temp_1182;
                    temp_927 = temp_1183;
                    temp_928 = temp_1188;
                    temp_929 = temp_1189;
                    temp_930 = temp_1190;
                    temp_931 = intBitsToFloat(temp_1191);
                    temp_932 = intBitsToFloat(temp_1192);
                    temp_933 = temp_1195;
                    temp_961 = temp_1178;
                    temp_934 = fma(temp_1186, fp_c3.data[0].z, fma(intBitsToFloat(temp_1185), fp_c3.data[0].x, temp_1184 * fp_c3.data[0].y));
                    temp_935 = intBitsToFloat(temp_1192);
                    temp_936 = temp_1196;
                    temp_937 = temp_1187;
                    temp_938 = temp_1193;
                    temp_939 = intBitsToFloat(temp_1191);
                    temp_962 = temp_1187;
                    temp_963 = intBitsToFloat(temp_1185);
                    temp_964 = temp_1184;
                    temp_965 = temp_1186;
                    temp_940 = temp_1199;
                }
            }
            temp_1200 = temp_914;
            temp_1201 = temp_915;
            temp_1202 = temp_916;
            temp_1203 = temp_917;
            temp_1204 = temp_918;
            temp_1205 = temp_919;
            temp_1206 = temp_920;
            temp_1207 = temp_921;
            temp_1208 = temp_922;
            temp_1209 = temp_923;
            temp_1210 = temp_924;
            temp_1211 = temp_925;
            temp_1212 = temp_926;
            temp_1213 = temp_927;
            temp_1214 = temp_928;
            temp_1215 = temp_929;
            temp_1216 = temp_930;
            temp_1217 = floatBitsToInt(temp_931);
            temp_1218 = floatBitsToInt(temp_932);
            temp_1219 = temp_933;
            temp_1220 = temp_961;
            temp_1221 = temp_934;
            temp_1222 = temp_935;
            temp_1223 = temp_936;
            temp_1224 = temp_937;
            temp_1225 = temp_938;
            temp_1226 = temp_939;
            temp_1227 = floatBitsToInt(temp_962);
            temp_1228 = floatBitsToInt(temp_963);
            temp_1229 = floatBitsToInt(temp_964);
            temp_1230 = floatBitsToInt(temp_965);
            temp_1231 = temp_940;
            temp_811 = temp_1200;
            temp_812 = temp_1201;
            temp_813 = temp_1202;
            temp_814 = temp_1203;
            temp_815 = temp_1204;
            temp_816 = temp_1205;
            temp_817 = temp_1206;
            temp_818 = temp_1207;
            temp_819 = temp_1208;
            temp_820 = temp_1209;
            temp_821 = temp_1210;
            temp_822 = temp_1211;
            temp_823 = temp_1212;
            temp_824 = temp_1213;
            temp_825 = temp_1214;
            temp_826 = temp_1215;
            temp_827 = temp_1216;
            temp_828 = temp_1217;
            temp_829 = temp_1218;
            temp_830 = temp_1219;
            temp_831 = temp_1221;
            temp_832 = temp_1222;
            temp_833 = temp_1223;
            temp_834 = temp_1224;
            temp_835 = temp_1225;
            temp_836 = temp_1226;
            temp_846 = intBitsToFloat(temp_1231);
            temp_799 = intBitsToFloat(temp_1231);
            if (!(!((temp_1220 & 1) != 0)))
            {
                temp_1232 = fma(temp_218, 0.5, 0.5) * fma(temp_218, 0.5, 0.5) * 0.5;
                temp_1233 = (-(temp_1232)) + 1.0;
                temp_1234 = temp_1224 * temp_1225;
                temp_1235 = 1.0 + fp_c5.data[21].y;
                temp_1236 = (-1.0 + fp_c5.data[21].y) * (-1.0 + fp_c5.data[21].y);
                temp_1237 = temp_891 ? temp_789 : 1.0;
                temp_1238 = clamp(0.0 + temp_1222, 0.0, 1.0) + temp_1226;
                temp_1239 = clamp(1.0 + (-(fp_c5.data[21].x)), 0.0, 1.0) * temp_1237;
                temp_1240 = temp_1205 * temp_1225;
                temp_1241 = 1.0 / fma(temp_1233, temp_1207, temp_1232);
                temp_1242 = fma(exp2(fma(temp_1203, -5.55472994, -6.98316002) * temp_1203), 0.959999979, 0.0399999991);
                temp_1243 = temp_1208 * 0.318309873;
                temp_1244 = temp_1204 * temp_1225;
                temp_1245 = !temp_891 ? clamp(temp_792 + (1.0 + (-(fp_c5.data[50].x))), 0.0, 1.0) : 1.0;
                temp_1246 = fma(temp_1236, exp2(log2(abs(min(max(fma((-(temp_266)), temp_1201, fma((-(temp_258)), temp_1200, (-(temp_260 * temp_1221)))), 0.00100000005), 1.0))) * (1.0 / fp_c5.data[21].y)), fma(temp_1236, -0.200000003, 0.200000003)) * (temp_1235 * (1.0 / (fma(temp_1236, fp_c5.data[21].y, temp_1235 * fma(temp_1236, -0.400000006, 0.400000006)) * 6.28318548))) * fp_c5.data[21].x;
                temp_1247 = temp_1208 * (temp_1242 * (temp_786 * (1.0 / max(fma(fma(temp_786 * temp_786, temp_1223, (-(temp_1223))), temp_1223, 1.0), 9.99999997E-07)) * (temp_786 * (1.0 / max(fma(fma(temp_786 * temp_786, temp_1223, (-(temp_1223))), temp_1223, 1.0), 9.99999997E-07))) * 0.318309873 * max(0.0, 1.0 / fma(temp_1233, temp_1206, temp_1232) * temp_1241 * 0.25) * temp_1206) * (temp_1237 * temp_1202));
                temp_1248 = temp_1245 * temp_1246;
                temp_941 = floatBitsToInt(temp_1242);
                temp_942 = floatBitsToInt(temp_1243);
                temp_943 = floatBitsToInt(temp_1241);
                temp_944 = fma(temp_1238 * temp_246 * (temp_1234 * temp_1239), temp_1243, temp_881);
                temp_945 = fma(temp_1238 * temp_245 * (temp_1240 * temp_1239), temp_1243, temp_882);
                temp_946 = fma(temp_1238 * temp_247 * (temp_1244 * temp_1239), temp_1243, temp_883);
                temp_947 = fma(temp_1224, temp_1247, temp_884);
                temp_948 = fma(temp_21 * temp_1234, temp_1248, temp_885);
                temp_949 = fma(temp_22 * temp_1240, temp_1248, temp_886);
                temp_950 = fma(temp_23 * temp_1244 * temp_1246, temp_1245, temp_887);
                temp_951 = fma(temp_1205, temp_1247, temp_888);
                temp_952 = fma(temp_1204, temp_1247, temp_889);
            }
            temp_1249 = temp_941;
            temp_1250 = temp_942;
            temp_1251 = temp_943;
            temp_1252 = temp_944;
            temp_1253 = temp_945;
            temp_1254 = temp_946;
            temp_1255 = temp_947;
            temp_1256 = temp_948;
            temp_1257 = temp_949;
            temp_1258 = temp_950;
            temp_1259 = temp_951;
            temp_1260 = temp_952;
            temp_1261 = temp_847 + 1;
            temp_806 = temp_1261;
            temp_807 = temp_1227;
            temp_808 = temp_1228;
            temp_809 = temp_1229;
            temp_810 = temp_1230;
            temp_281 = temp_1249;
            temp_794 = temp_1250;
            temp_795 = temp_1251;
            temp_837 = temp_1252;
            temp_838 = temp_1253;
            temp_839 = temp_1254;
            temp_840 = temp_1255;
            temp_841 = temp_1256;
            temp_842 = temp_1257;
            temp_843 = temp_1258;
            temp_844 = temp_1259;
            temp_845 = temp_1260;
            temp_796 = temp_1256;
            temp_797 = temp_1258;
            temp_798 = temp_1257;
            temp_800 = temp_1252;
            temp_801 = temp_1253;
            temp_802 = temp_1254;
            temp_803 = temp_1255;
            temp_804 = temp_1259;
            temp_805 = temp_1260;
            if (temp_1261 >= temp_793)
            {
                temp_1262 = true;
                if (temp_1262)
                {
                    break;
                }
            }
        }
        while (true);
        temp_1262 = false;
    }
    temp_1263 = temp_796;
    temp_1264 = temp_797;
    temp_1265 = temp_798;
    temp_1266 = temp_799;
    temp_1267 = temp_800;
    temp_1268 = temp_801;
    temp_1269 = temp_802;
    temp_1270 = temp_803;
    temp_1271 = temp_804;
    temp_1272 = temp_805;
    temp_1273 = temp_258 * temp_230;
    temp_1274 = temp_260 * temp_229;
    temp_1275 = temp_266 * temp_228;
    temp_1276 = temp_1275 + (temp_1274 + temp_1273) + (temp_1275 + (temp_1274 + temp_1273));
    temp_1277 = fma(temp_230, (-(temp_1276)), temp_258);
    temp_1278 = fma(temp_229, (-(temp_1276)), temp_260);
    temp_1279 = fma(temp_228, (-(temp_1276)), temp_266);
    temp_1280 = fma(temp_1279, fp_c3.data[11].z, fma(temp_1278, fp_c3.data[11].x, temp_1277 * fp_c3.data[11].y));
    temp_1281 = fma(temp_1279, fp_c3.data[12].z, fma(temp_1278, fp_c3.data[12].x, temp_1277 * fp_c3.data[12].y));
    temp_1282 = fma(temp_1279, fp_c3.data[13].z, fma(temp_1278, fp_c3.data[13].x, temp_1277 * fp_c3.data[13].y));
    temp_1283 = 1.0 / max(abs(temp_93), max(abs(temp_89), abs(temp_87)));
    temp_1284 = 1.0 / max(abs(temp_1282), max(abs(temp_1280), abs(temp_1281)));
    temp_1285 = textureLod(fp_t_tcb_34, vec3(temp_89 * temp_1283, temp_87 * temp_1283, temp_93 * (-(temp_1283))), fp_c6.data[97].x).xyzw;
    temp_1286 = textureLod(fp_t_tcb_34, vec3(temp_1280 * temp_1284, temp_1281 * temp_1284, temp_1282 * (-(temp_1284))), temp_218 * fp_c6.data[97].x).xyzw;
    temp_1287 = ((-(temp_218)) + 1.0) * ((-(temp_218)) + 1.0) * (((-(temp_218)) + 1.0) * ((-(temp_218)) + 1.0));
    temp_1288 = clamp(fma(sqrt(temp_251), 0.0199999996, -2.0), 0.0, 1.0);
    temp_1289 = clamp(0.0 + min(temp_1287 * fma(temp_1287, 1.89499998, -0.168799996), fma(temp_791, fma(temp_791, fma(temp_791, -5.06899977, 8.40400028), -4.85300016), 0.9903)), 0.0, 1.0);
    temp_1290 = (-(temp_1288)) + 1.0;
    if (!((-(temp_1288)) > -1.0))
    {
        temp_1291 = 0.0;
        temp_1292 = 0.0;
        temp_1293 = 0.0;
        temp_1294 = 0.0;
        temp_1295 = 0.0;
        temp_1296 = 0.0;
    }
    else
    {
        temp_1297 = fma(temp_179, fp_c3.data[1].z, fma(temp_180, fp_c3.data[1].x, temp_178 * fp_c3.data[1].y));
        temp_1298 = fma(temp_179, fp_c3.data[0].z, fma(temp_180, fp_c3.data[0].x, temp_178 * fp_c3.data[0].y));
        temp_1299 = fma(temp_179, fp_c3.data[2].z, fma(temp_180, fp_c3.data[2].x, temp_178 * fp_c3.data[2].y));
        temp_1300 = (-(temp_258)) + temp_1297;
        temp_1301 = (-(temp_260)) + temp_1298;
        temp_1302 = (-(temp_266)) + temp_1299;
        temp_1303 = fma(temp_218, 0.5, 0.5) * fma(temp_218, 0.5, 0.5) * 0.5;
        temp_1304 = clamp(fma(temp_228, temp_1299, fma(temp_229, temp_1298, temp_230 * temp_1297)), 0.0, 1.0);
        temp_1305 = max(0.0, fma(temp_39, temp_186, fma(temp_42, temp_185, fma(temp_36, 0.282094806, temp_37 * temp_183)))) * 3.14159274;
        temp_1306 = inversesqrt(fma(temp_1302, temp_1302, fma(temp_1301, temp_1301, temp_1300 * temp_1300)));
        temp_1307 = max(0.0, fma(temp_40, temp_186, fma(temp_41, temp_185, fma(temp_71, 0.282094806, temp_38 * temp_183)))) * 3.14159274;
        temp_1308 = max(clamp(temp_786 * (1.0 / (min(max(temp_182, 9.99999997E-07), 1.0) * min(max(temp_182, 9.99999997E-07), 1.0))), 0.0, 1.0), 0.00499999989);
        temp_1309 = temp_1300 * temp_1306;
        temp_1310 = temp_1301 * temp_1306;
        temp_1311 = temp_1302 * temp_1306;
        temp_1312 = (-(temp_1303)) + 1.0;
        temp_1313 = clamp(fma(temp_228, temp_1311, fma(temp_229, temp_1310, temp_230 * temp_1309)), 0.0, 1.0);
        temp_1314 = clamp(fma(temp_1299, temp_1311, fma(temp_1298, temp_1310, temp_1297 * temp_1309)), 0.0, 1.0);
        temp_1315 = fp_c5.data[21].y + 1.0;
        temp_1316 = (fp_c5.data[21].y + -1.0) * (fp_c5.data[21].y + -1.0);
        temp_1317 = max(0.0, fma(temp_34, temp_186, fma(temp_35, temp_185, fma(temp_32, 0.282094806, temp_33 * temp_183)))) * 3.14159274;
        temp_1318 = temp_1290 * (clamp((-(fp_c5.data[21].x)) + 1.0, 0.0, 1.0) * (fma(exp2(temp_1314 * fma(temp_1314, -5.55472994, -6.98316002)), 0.959999979, 0.0399999991) * (temp_1304 * (temp_1308 * (1.0 / max(fma(temp_1313, fma(temp_1313, temp_1308 * temp_1308, (-(temp_1313))), 1.0), 9.99999997E-07)) * (temp_1308 * (1.0 / max(fma(temp_1313, fma(temp_1313, temp_1308 * temp_1308, (-(temp_1313))), 1.0), 9.99999997E-07))) * 0.318309873 * max(0.0, 1.0 / fma(temp_1312, temp_1304, temp_1303) * (1.0 / fma(temp_1312, clamp((-(temp_1275)) + ((-(temp_1274)) + (-(temp_1273))), 0.0, 1.0), temp_1303)) * 0.25)))));
        temp_1319 = fma(temp_1316, exp2(log2(abs(min(max(fma(temp_266, temp_1299, fma(temp_260, temp_1298, temp_258 * temp_1297)), 0.00100000005), 1.0))) * (1.0 / fp_c5.data[21].y)), fma(temp_1316, -0.200000003, 0.200000003)) * (temp_1315 * (1.0 / (fma(temp_1316, fp_c5.data[21].y, temp_1315 * fma(temp_1316, -0.400000006, 0.400000006)) * 6.28318548))) * fp_c5.data[21].x;
        temp_1320 = temp_1290 * temp_1319;
        temp_1291 = temp_21 * temp_1317 * temp_1320;
        temp_1292 = temp_1290 * (temp_23 * temp_1305 * temp_1319);
        temp_1293 = temp_22 * temp_1307 * temp_1320;
        temp_1294 = temp_1317 * temp_1318;
        temp_1295 = temp_1307 * temp_1318;
        temp_1296 = temp_1305 * temp_1318;
    }
    temp_1321 = temp_1291;
    temp_1322 = temp_1292;
    temp_1323 = temp_1293;
    temp_1324 = temp_1294;
    temp_1325 = temp_1295;
    temp_1326 = temp_1296;
    temp_1327 = log2(fp_c6.data[95].x);
    temp_1328 = sqrt(temp_251) * temp_266;
    temp_1329 = 1.0 / fp_c6.data[95].z;
    temp_1330 = 1.0 / (((-(temp_1327)) + log2(fp_c6.data[95].y)) * 0.693147182);
    temp_1331 = gl_FragCoord.x * fp_c3.data[18].z;
    temp_1332 = gl_FragCoord.y * fp_c3.data[18].w;
    temp_1333 = texture(fp_t_tcb_26, vec3(temp_1331 * fp_c6.data[96].x, temp_1332 * fp_c6.data[96].y, exp2(log2(abs(((-(temp_1327)) + log2(min(max((-(temp_1328)), fp_c6.data[95].x), fp_c6.data[95].y))) * 0.693147182 * temp_1330)) * temp_1329) * fp_c6.data[96].z)).x;
    temp_1334 = fma(temp_87, 0.5, 0.5);
    temp_1335 = temp_788 * temp_1266 * fp_c6.data[68].x;
    temp_1336 = temp_789 * temp_1266 * fp_c6.data[68].x;
    temp_1337 = exp2(log2(abs(temp_1285.w)) * fp_c3.data[64].y) * fp_c3.data[64].x;
    temp_1338 = fma((-(temp_1289)) + clamp(fma(temp_791, fma(temp_791, 0.193900004, fma(temp_1287, 1.40400004, -0.522800028)), fma(temp_1287, fma(temp_1287, fma(temp_1287, 2.66100001, -3.60299993), 1.699), 0.604499996)), 0.0, 1.0), 0.0399999991, temp_1289) * (exp2(log2(abs(temp_1286.w)) * fp_c3.data[64].y) * fp_c3.data[64].x);
    temp_1339 = fma(fp_c6.data[94].z, fp_c3.data[1].z, fma(fp_c6.data[94].x, fp_c3.data[1].x, fp_c6.data[94].y * fp_c3.data[1].y));
    temp_1340 = fma(fp_c6.data[94].z, fp_c3.data[0].z, fma(fp_c6.data[94].x, fp_c3.data[0].x, fp_c6.data[94].y * fp_c3.data[0].y));
    temp_1341 = fma(fp_c6.data[94].z, fp_c3.data[2].z, fma(fp_c6.data[94].x, fp_c3.data[2].x, fp_c6.data[94].y * fp_c3.data[2].y));
    temp_1342 = temp_788 * (((-(fp_c6.data[68].x)) + 1.0) * fp_c7.data[2].x);
    temp_1343 = temp_788 * fp_c7.data[2].y;
    temp_1344 = fma(min(fma(temp_36, 0.032271646, fma(temp_32, 0.0843181387, temp_71 * 0.165476814)) * (1.0 / uintBitsToFloat(fp_s2.data[35])), 1.0) + -1.0, fp_c6.data[68].x, 1.0);
    temp_1345 = temp_1344 * temp_1343;
    temp_1346 = clamp((temp_1333 + max(0.0, (-(temp_1328)) + (-(fp_c6.data[95].y)))) * (1.0 / (-(temp_1328))), 0.0, 1.0);
    if (!(0.0 != fp_c6.data[101].z))
    {
        temp_1347 = clamp(fma(fma(temp_266, temp_1341, fma(temp_260, temp_1340, temp_258 * temp_1339)), -0.5, 0.5), 0.0, 1.0);
        temp_1348 = log2(abs((-(clamp(fma(sqrt(temp_251), fp_c6.data[100].x, (-(fp_c6.data[100].y))), 0.0, 1.0))) + 1.0));
        temp_1349 = texture(fp_t_tcb_36, vec2(fma(sqrt((-(temp_1347)) + 1.0) * 0.636619747, (-(fma(temp_1347, fma(temp_1347, fma(temp_1347, -0.0187292993, 0.0742609948), -0.212114394), 1.57072878))), 1.0), fma(fma(exp2(temp_1348 * fp_c6.data[102].y), (-(fp_c6.data[102].w)) + 1.0, fp_c6.data[102].w), 0.5, 0.5))).xyz;
        temp_1350 = clamp(((-(exp2(temp_1348 * fp_c6.data[102].x))) + 1.0) * fp_c6.data[102].z, 0.0, 1.0);
        temp_1351 = clamp(((-(exp2(log2(abs((-(clamp(fma(sqrt(temp_251), fp_c6.data[101].x, (-(fp_c6.data[101].y))), 0.0, 1.0))) + 1.0)) * fp_c6.data[103].x))) + 1.0) * fma((-(exp2(log2(abs(clamp(0.0 + (-(temp_258)), 0.0, 1.0))) * fp_c6.data[103].z))), fp_c6.data[103].w, 1.0) * fp_c6.data[104].w, 0.0, 1.0);
        temp_1352 = (-(temp_1351)) + 1.0;
        temp_1353 = temp_1350 * temp_1352;
        temp_1354 = fma(temp_1349.x, temp_1353, temp_1351 * fp_c6.data[104].x);
        temp_1355 = fma(temp_1349.y, temp_1353, temp_1351 * fp_c6.data[104].y);
        temp_1356 = fma(temp_1349.z, temp_1353, temp_1351 * fp_c6.data[104].z);
        temp_1357 = temp_1346 * fma((-((-(temp_1350)) + 1.0)), temp_1352, 1.0);
    }
    else
    {
        temp_1358 = fma((-(temp_1339)) + (-(fp_c3.data[1].y)), fp_c6.data[100].z, temp_1339);
        temp_1359 = fma((-(temp_1340)) + (-(fp_c3.data[0].y)), fp_c6.data[100].z, temp_1340);
        temp_1360 = fma((-(temp_1341)) + (-(fp_c3.data[2].y)), fp_c6.data[100].z, temp_1341);
        temp_1361 = inversesqrt(fma(temp_1360, temp_1360, fma(temp_1359, temp_1359, temp_1358 * temp_1358)));
        temp_1362 = fma(temp_266, temp_1360 * temp_1361, fma(temp_260, temp_1359 * temp_1361, temp_258 * (temp_1358 * temp_1361)));
        temp_1363 = clamp(fma(temp_1362, -0.5, 0.5), 0.0, 1.0);
        temp_1364 = texture(fp_t_tcb_36, vec2(fma(sqrt((-(temp_1363)) + 1.0) * 0.636619747, (-(fma(temp_1363, fma(temp_1363, fma(temp_1363, -0.0187292993, 0.0742609948), -0.212114394), 1.57072878))), 1.0), fma(exp2(log2(abs(fma(clamp(0.0 + temp_268, 0.0, 1.0), 0.5, 0.5))) * fp_c6.data[102].y), 0.5, 0.5))).xyz;
        temp_1365 = 1.0 / fp_c6.data[100].x;
        temp_1366 = (1.0 + fp_c6.data[100].y) * temp_1365;
        temp_1367 = temp_1366 * exp2(exp2(log2(abs(1.0 / max(fp_c6.data[102].x, 0.100000001) * 30.0)) * 0.5) * log2(abs(max(0.0, fma((-(temp_1365)), fp_c6.data[100].y, sqrt(temp_251))) * (1.0 / temp_1366)))) * fma(fma(temp_1362, 0.5, 0.5), -1.0 + fp_c6.data[100].w, 1.0) * (fp_c6.data[102].z * 1.17647052);
        temp_1368 = exp2(temp_1367 * -0.000216404267);
        temp_1369 = temp_1346 * clamp(((-(exp2(log2(abs((-(clamp(fma(sqrt(temp_251), fp_c6.data[101].x, (-(fp_c6.data[101].y))), 0.0, 1.0))) + 1.0)) * fp_c6.data[103].x))) + 1.0) * fma((-(exp2(log2(abs(clamp(0.0 + (-(temp_258)), 0.0, 1.0))) * fp_c6.data[103].z))), fp_c6.data[103].w, 1.0) * fp_c6.data[104].w, 0.0, 1.0);
        temp_1370 = 1.0 / min(max((-(temp_1368)) + 1.0, 9.99999975E-05), 1.0);
        temp_1371 = ((-(exp2(temp_1346 * (temp_1367 * -0.000150000007) * 1.44269502))) + 1.0) * 1.33333325;
        temp_1372 = temp_1370 * temp_1371;
        temp_1373 = temp_1364.y * temp_1372;
        temp_1374 = temp_1364.x * temp_1372;
        temp_1375 = temp_1364.z * temp_1371 * temp_1370;
        temp_1376 = fma(temp_1369, (-(temp_1373)) + fp_c6.data[104].y, temp_1373);
        temp_1377 = fma(temp_1369, (-(temp_1374)) + fp_c6.data[104].x, temp_1374);
        temp_1378 = (-(temp_1375)) + fp_c6.data[104].z;
        temp_1379 = (-(temp_1369)) + 1.0;
        temp_1380 = fma(temp_1369, temp_1378, temp_1375);
        temp_1381 = fma(temp_1380, 0.114478, fma(temp_1377, 0.298911989, temp_1376 * 0.586610973));
        temp_1382 = temp_1381 > 5.0;
        temp_1383 = temp_1379;
        temp_1384 = temp_1368;
        temp_1385 = temp_1378;
        temp_1357 = fma((-(temp_1368)), temp_1379, 1.0);
        if (!temp_1382)
        {
            temp_1383 = temp_1380;
            temp_1384 = temp_1377;
            temp_1385 = temp_1376;
        }
        temp_1386 = temp_1383;
        temp_1387 = temp_1384;
        temp_1388 = temp_1385;
        temp_1389 = temp_1386;
        temp_1390 = temp_1387;
        temp_1391 = temp_1388;
        temp_1392 = temp_1386;
        if (!(!temp_1382))
        {
            temp_1393 = temp_1381 + -5.0;
            temp_1394 = abs(temp_1393) > 1.0;
            if (!temp_1394)
            {
                temp_1389 = -0.0 + abs(temp_1393);
            }
            temp_1395 = temp_1389;
            temp_1396 = temp_1395;
            temp_1397 = temp_1395;
            if (temp_1394)
            {
                temp_1396 = 1.0 / abs(temp_1393);
            }
            temp_1398 = temp_1396;
            if (temp_1394)
            {
                temp_1397 = temp_1398;
            }
            temp_1399 = temp_1397;
            temp_1400 = temp_1399 * temp_1399;
            temp_1401 = fma(temp_1400 * fma(temp_1400, fma(temp_1400, -0.823362947, -5.67486715), -6.5655551) * temp_1399, 1.0 / fma(temp_1400, fma(temp_1400, temp_1400 + 11.3353882, 28.8424683), 19.6966705), temp_1399);
            temp_1402 = floatBitsToInt(temp_1401);
            if (temp_1394)
            {
                temp_1402 = floatBitsToInt((-(temp_1401)) + 1.57079637);
            }
            temp_1403 = temp_1402;
            temp_1404 = intBitsToFloat(temp_1403);
            if (!(!(abs(temp_1393) <= intBitsToFloat(0x7F800000))))
            {
                temp_1404 = intBitsToFloat(floatBitsToInt(temp_1393) & 0x80000000 | temp_1403);
            }
            temp_1405 = temp_1404;
            temp_1406 = (temp_1405 + 5.0) * (1.0 / temp_1381);
            temp_1390 = temp_1377 * temp_1406;
            temp_1391 = temp_1376 * temp_1406;
            temp_1392 = temp_1380 * temp_1406;
        }
        temp_1407 = temp_1390;
        temp_1408 = temp_1391;
        temp_1409 = temp_1392;
        temp_1354 = temp_1407;
        temp_1355 = temp_1408;
        temp_1356 = temp_1409;
    }
    temp_1410 = temp_1354;
    temp_1411 = temp_1355;
    temp_1412 = temp_1356;
    temp_1413 = temp_1357;
    if (temp_187)
    {
        temp_120 = min(temp_14, temp_15);
    }
    temp_1414 = temp_120;
    temp_1415 = clamp(0.0 + temp_1331, 0.0, 1.0);
    temp_1416 = fma(temp_1321, fp_c6.data[68].x, temp_1263) + (fma(temp_1286.x * temp_1338, temp_1345, temp_1324 * temp_1335) + (fma(temp_1285.x * temp_1337 * temp_246, temp_1342, fma(max(0.0, temp_189), temp_1336, fma(temp_1334, (-(fp_c6.data[74].x)) + fp_c6.data[73].x, fp_c6.data[74].x)) * temp_246) + temp_1267 + temp_1270));
    temp_1417 = fma(temp_1323, fp_c6.data[68].x, temp_1265) + (fma(temp_1286.y * temp_1338, temp_1345, temp_1325 * temp_1335) + (fma(temp_1285.y * temp_1337 * temp_245, temp_1342, fma(max(0.0, fma(clamp((temp_77 + (-(temp_92))) * temp_110, 0.0, 1.0), temp_77 + (-(temp_190)), temp_190)), temp_1336, fma(temp_1334, (-(fp_c6.data[74].y)) + fp_c6.data[73].y, fp_c6.data[74].y)) * temp_245) + temp_1268 + temp_1271));
    temp_1418 = fma(temp_1322, fp_c6.data[68].x, temp_1264) + (fma(temp_1286.z * temp_1338 * temp_1343, temp_1344, temp_1326 * temp_1335) + (fma(temp_1285.z * temp_1337 * temp_247, temp_1342, fma(max(0.0, temp_202), temp_1336, fma(temp_1334, (-(fp_c6.data[74].z)) + fp_c6.data[73].z, fp_c6.data[74].z)) * temp_247) + temp_1269 + temp_1272));
    temp_1419 = temp_20.w * clamp(((-(temp_62)) + (-(fp_c5.data[18].y))) * (1.0 / (fp_c5.data[18].z + (-(fp_c5.data[18].y)))), 0.0, 1.0) * (fp_c5.data[26].w * fp_c4.data[6].x);
    temp_1420 = clamp(0.0 + temp_1332, 0.0, 1.0);
    temp_1421 = fma((-(temp_1416)) + temp_1410, temp_1413, temp_1416);
    temp_1422 = fma((-(temp_1417)) + temp_1411, temp_1413, temp_1417);
    temp_1423 = fma((-(temp_1418)) + temp_1412, temp_1413, temp_1418);
    if (!(!(temp_1414 >= (-(temp_62)))))
    {
        temp_1424 = temp_1415 * fp_c6.data[96].x;
        temp_1425 = temp_1420 * fp_c6.data[96].y;
        temp_1426 = exp2(log2(abs(((-(temp_1327)) + log2(min(max((-(temp_62)), fp_c6.data[95].x), fp_c6.data[95].y))) * 0.693147182 * temp_1330)) * temp_1329) * fp_c6.data[96].z;
        temp_1427 = texture(fp_t_tcb_24, vec3(temp_1424, temp_1425, temp_1426)).xyz;
        temp_1428 = texture(fp_t_tcb_22, vec3(temp_1424, temp_1425, temp_1426)).xyz;
        temp_1429 = clamp(temp_62 * (-(1.0 / fp_c6.data[95].x)), 0.0, 1.0);
        out_attr0.x = fma(temp_1421, exp2((-(temp_1427.x * temp_1429))), temp_1428.x * temp_1429);
        out_attr0.y = fma(temp_1422, exp2((-(temp_1427.y * temp_1429))), temp_1428.y * temp_1429);
        out_attr0.z = fma(temp_1423, exp2((-(temp_1427.z * temp_1429))), temp_1428.z * temp_1429);
        out_attr0.w = temp_1419;
        return;
    }
    temp_1430 = temp_1330 * 0.693147182;
    temp_1431 = temp_1415 * fp_c6.data[96].x;
    temp_1432 = temp_1420 * fp_c6.data[96].y;
    temp_1433 = exp2(temp_1329 * log2(abs(((-(temp_1327)) + log2(min(max((-(temp_62)), fp_c6.data[95].x), fp_c6.data[95].y))) * temp_1430))) * fp_c6.data[96].z;
    temp_1434 = texture(fp_t_tcb_24, vec3(temp_1431, temp_1432, temp_1433)).xyz;
    temp_1435 = exp2(log2(abs(((-(temp_1327)) + log2(min(max(temp_1414, fp_c6.data[95].x), fp_c6.data[95].y))) * temp_1430)) * temp_1329) * fp_c6.data[96].z;
    temp_1436 = texture(fp_t_tcb_24, vec3(temp_1431, temp_1432, temp_1435)).xyz;
    temp_1437 = texture(fp_t_tcb_22, vec3(temp_1431, temp_1432, temp_1435)).xyz;
    temp_1438 = texture(fp_t_tcb_22, vec3(temp_1431, temp_1432, temp_1433)).xyz;
    temp_1439 = 1.0 / fp_c6.data[95].x;
    temp_1440 = clamp(temp_62 * (-(temp_1439)), 0.0, 1.0);
    temp_1441 = clamp(temp_1414 * temp_1439, 0.0, 1.0);
    out_attr0.x = fma(temp_1421, exp2(fma(temp_1436.x, temp_1441, (-(temp_1440 * temp_1434.x)))), fma(temp_1440, temp_1438.x, (-(temp_1437.x * temp_1441))));
    out_attr0.y = fma(temp_1422, exp2(fma(temp_1436.y, temp_1441, (-(temp_1440 * temp_1434.y)))), fma(temp_1440, temp_1438.y, (-(temp_1437.y * temp_1441))));
    out_attr0.z = fma(temp_1423, exp2(fma(temp_1436.z, temp_1441, (-(temp_1440 * temp_1434.z)))), fma(temp_1440, temp_1438.z, (-(temp_1437.z * temp_1441))));
    out_attr0.w = temp_1419;
    return;
}
