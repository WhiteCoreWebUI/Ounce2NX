// Replacement for Zelda's pixel shader 2f407711b4a6f52d, one of the Model shaders with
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

layout (binding = 2, std140) uniform _fp_c0
{
    precise vec4 data[4096];
} fp_c0;

layout (binding = 3, std140) uniform _fp_c3
{
    precise vec4 data[4096];
} fp_c3;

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

layout (binding = 3, std430) buffer _fp_s3
{
    uint data[];
} fp_s3;

layout (binding = 0) uniform sampler2D fp_t_tcb_20;
layout (binding = 1) uniform sampler2D fp_t_tcb_3A;
layout (binding = 2) uniform sampler2D fp_t_tcb_A;
layout (binding = 3) uniform sampler2DArray fp_t_tcb_2A;
layout (binding = 4) uniform sampler2D fp_t_tcb_38;
layout (binding = 5) uniform sampler2D fp_t_tcb_C;
layout (binding = 6) uniform sampler2D fp_t_tcb_12;
layout (binding = 7) uniform sampler2D fp_t_tcb_28;
layout (binding = 8) uniform sampler2D fp_t_tcb_8;
layout (binding = 9) uniform sampler2D fp_t_tcb_32;
layout (binding = 10) uniform sampler2D fp_t_tcb_30;
layout (binding = 11) uniform sampler3D fp_t_tcb_26;
layout (binding = 12) uniform samplerCube fp_t_tcb_34;
layout (binding = 13) uniform sampler2D fp_t_tcb_36;
layout (binding = 14) uniform sampler3D fp_t_tcb_24;
layout (binding = 15) uniform sampler3D fp_t_tcb_22;
layout (location = 2) in vec4 in_attr2;
layout (location = 3) in vec4 in_attr3;
layout (location = 4) in vec4 in_attr4;
layout (location = 5) in vec4 in_attr5;
layout (location = 6) in vec4 in_attr6;
layout (location = 14) in vec4 in_attr14;

layout (location = 0) out vec4 out_attr0;


void main()
{
    precise float temp_0;
    precise float temp_1;
    precise float temp_2;
    precise float temp_3;
    precise vec4 temp_4;
    precise float temp_5;
    precise float temp_6;
    precise vec3 temp_7;
    precise vec2 temp_8;
    precise float temp_9;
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
    bool temp_23;
    int temp_24;
    bool temp_25;
    int temp_26;
    precise float temp_27;
    int temp_28;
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
    int temp_40;
    precise float temp_41;
    precise float temp_42;
    precise float temp_43;
    precise float temp_44;
    int temp_45;
    int temp_46;
    int temp_47;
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
    bool temp_102;
    bool temp_103;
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
    int temp_119;
    precise float temp_120;
    precise float temp_121;
    precise float temp_122;
    precise float temp_123;
    precise float temp_124;
    precise float temp_125;
    precise float temp_126;
    precise float temp_127;
    precise vec2 temp_128;
    precise float temp_129;
    precise float temp_130;
    precise float temp_131;
    precise float temp_132;
    precise float temp_133;
    precise float temp_134;
    precise float temp_135;
    precise float temp_136;
    precise vec3 temp_137;
    precise float temp_138;
    precise float temp_139;
    precise float temp_140;
    bool temp_141;
    bool temp_142;
    precise float temp_143;
    precise float temp_144;
    bool temp_145;
    precise float temp_146;
    precise float temp_147;
    precise float temp_148;
    precise float temp_149;
    precise vec3 temp_150;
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
    precise vec3 temp_161;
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
    precise vec3 temp_176;
    precise float temp_177;
    precise float temp_178;
    precise float temp_179;
    precise float temp_180;
    precise float temp_181;
    precise float temp_182;
    precise vec3 temp_183;
    precise float temp_184;
    precise float temp_185;
    precise float temp_186;
    precise float temp_187;
    precise float temp_188;
    precise float temp_189;
    precise vec2 temp_190;
    precise vec4 temp_191;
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
    int temp_266;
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
    bool temp_397;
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
    bool temp_424;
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
    bool temp_445;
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
    precise float temp_467;
    precise float temp_468;
    precise float temp_469;
    precise float temp_470;
    precise float temp_471;
    precise float temp_472;
    bool temp_473;
    precise float temp_474;
    precise float temp_475;
    bool temp_476;
    precise float temp_477;
    precise float temp_478;
    precise float temp_479;
    precise float temp_480;
    int temp_481;
    precise float temp_482;
    precise float temp_483;
    precise float temp_484;
    precise float temp_485;
    precise float temp_486;
    precise float temp_487;
    precise float temp_488;
    precise float temp_489;
    precise float temp_490;
    precise float temp_491;
    precise float temp_492;
    precise float temp_493;
    precise float temp_494;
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
    precise float temp_506;
    precise float temp_507;
    precise float temp_508;
    precise float temp_509;
    precise float temp_510;
    precise float temp_511;
    precise float temp_512;
    int temp_513;
    int temp_514;
    int temp_515;
    int temp_516;
    int temp_517;
    int temp_518;
    int temp_519;
    int temp_520;
    precise float temp_521;
    precise float temp_522;
    precise float temp_523;
    precise float temp_524;
    precise float temp_525;
    precise float temp_526;
    precise float temp_527;
    precise float temp_528;
    precise float temp_529;
    precise float temp_530;
    int temp_531;
    int temp_532;
    precise float temp_533;
    bool temp_534;
    precise float temp_535;
    precise float temp_536;
    precise float temp_537;
    precise float temp_538;
    precise float temp_539;
    precise float temp_540;
    int temp_541;
    int temp_542;
    int temp_543;
    int temp_544;
    precise float temp_545;
    int temp_546;
    int temp_547;
    precise float temp_548;
    precise float temp_549;
    precise float temp_550;
    int temp_551;
    int temp_552;
    int temp_553;
    int temp_554;
    int temp_555;
    int temp_556;
    int temp_557;
    int temp_558;
    bool temp_559;
    int temp_560;
    int temp_561;
    int temp_562;
    int temp_563;
    int temp_564;
    precise float temp_565;
    int temp_566;
    int temp_567;
    precise float temp_568;
    int temp_569;
    precise float temp_570;
    precise float temp_571;
    int temp_572;
    int temp_573;
    precise float temp_574;
    precise float temp_575;
    precise float temp_576;
    int temp_577;
    int temp_578;
    bool temp_579;
    int temp_580;
    int temp_581;
    int temp_582;
    precise float temp_583;
    int temp_584;
    int temp_585;
    int temp_586;
    int temp_587;
    int temp_588;
    int temp_589;
    int temp_590;
    precise float temp_591;
    int temp_592;
    int temp_593;
    precise float temp_594;
    precise float temp_595;
    precise float temp_596;
    int temp_597;
    int temp_598;
    int temp_599;
    int temp_600;
    int temp_601;
    int temp_602;
    int temp_603;
    bool temp_604;
    int temp_605;
    int temp_606;
    int temp_607;
    int temp_608;
    int temp_609;
    precise float temp_610;
    int temp_611;
    int temp_612;
    precise float temp_613;
    int temp_614;
    precise float temp_615;
    int temp_616;
    int temp_617;
    precise float temp_618;
    int temp_619;
    precise float temp_620;
    precise float temp_621;
    precise float temp_622;
    precise float temp_623;
    precise float temp_624;
    precise float temp_625;
    precise float temp_626;
    int temp_627;
    int temp_628;
    int temp_629;
    int temp_630;
    int temp_631;
    int temp_632;
    int temp_633;
    int temp_634;
    precise float temp_635;
    precise float temp_636;
    precise float temp_637;
    precise float temp_638;
    precise float temp_639;
    bool temp_640;
    bool temp_641;
    int temp_642;
    bool temp_643;
    bool temp_644;
    precise float temp_645;
    precise float temp_646;
    int temp_647;
    int temp_648;
    int temp_649;
    bool temp_650;
    int temp_651;
    int temp_652;
    int temp_653;
    bool temp_654;
    bool temp_655;
    uint temp_656;
    precise float temp_657;
    uint temp_658;
    precise float temp_659;
    bool temp_660;
    bool temp_661;
    precise float temp_662;
    precise float temp_663;
    bool temp_664;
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
    int temp_680;
    int temp_681;
    int temp_682;
    int temp_683;
    int temp_684;
    int temp_685;
    bool temp_686;
    bool temp_687;
    precise float temp_688;
    bool temp_689;
    bool temp_690;
    bool temp_691;
    precise float temp_692;
    precise float temp_693;
    uint temp_694;
    precise float temp_695;
    bool temp_696;
    bool temp_697;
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
    bool temp_720;
    precise float temp_721;
    precise float temp_722;
    precise float temp_723;
    precise float temp_724;
    precise float temp_725;
    precise float temp_726;
    precise float temp_727;
    precise float temp_728;
    precise float temp_729;
    precise float temp_730;
    precise float temp_731;
    precise float temp_732;
    precise float temp_733;
    precise float temp_734;
    precise float temp_735;
    precise float temp_736;
    precise float temp_737;
    precise float temp_738;
    precise float temp_739;
    precise float temp_740;
    precise float temp_741;
    precise float temp_742;
    precise float temp_743;
    precise float temp_744;
    precise float temp_745;
    precise float temp_746;
    precise float temp_747;
    int temp_748;
    int temp_749;
    int temp_750;
    int temp_751;
    int temp_752;
    int temp_753;
    int temp_754;
    int temp_755;
    int temp_756;
    precise float temp_757;
    precise float temp_758;
    precise float temp_759;
    int temp_760;
    int temp_761;
    int temp_762;
    int temp_763;
    int temp_764;
    int temp_765;
    int temp_766;
    int temp_767;
    int temp_768;
    bool temp_769;
    precise float temp_770;
    precise float temp_771;
    precise float temp_772;
    precise float temp_773;
    precise float temp_774;
    precise float temp_775;
    precise float temp_776;
    precise float temp_777;
    precise float temp_778;
    precise float temp_779;
    precise float temp_780;
    precise float temp_781;
    precise float temp_782;
    precise float temp_783;
    bool temp_784;
    bool temp_785;
    precise float temp_786;
    uint temp_787;
    precise float temp_788;
    bool temp_789;
    bool temp_790;
    precise float temp_791;
    precise float temp_792;
    precise float temp_793;
    precise float temp_794;
    precise float temp_795;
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
    precise float temp_806;
    precise float temp_807;
    precise float temp_808;
    precise float temp_809;
    precise float temp_810;
    precise float temp_811;
    bool temp_812;
    precise float temp_813;
    precise float temp_814;
    precise float temp_815;
    precise float temp_816;
    precise float temp_817;
    precise float temp_818;
    precise float temp_819;
    precise float temp_820;
    precise float temp_821;
    precise float temp_822;
    precise float temp_823;
    precise float temp_824;
    precise float temp_825;
    precise float temp_826;
    precise float temp_827;
    precise float temp_828;
    precise float temp_829;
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
    bool temp_842;
    int temp_843;
    int temp_844;
    int temp_845;
    int temp_846;
    int temp_847;
    int temp_848;
    int temp_849;
    bool temp_850;
    int temp_851;
    int temp_852;
    int temp_853;
    int temp_854;
    int temp_855;
    int temp_856;
    precise float temp_857;
    int temp_858;
    int temp_859;
    int temp_860;
    int temp_861;
    int temp_862;
    int temp_863;
    int temp_864;
    bool temp_865;
    int temp_866;
    int temp_867;
    int temp_868;
    int temp_869;
    int temp_870;
    precise float temp_871;
    int temp_872;
    int temp_873;
    precise float temp_874;
    bool temp_875;
    int temp_876;
    precise float temp_877;
    int temp_878;
    int temp_879;
    int temp_880;
    int temp_881;
    int temp_882;
    int temp_883;
    int temp_884;
    bool temp_885;
    int temp_886;
    int temp_887;
    int temp_888;
    int temp_889;
    int temp_890;
    precise float temp_891;
    int temp_892;
    int temp_893;
    precise float temp_894;
    int temp_895;
    precise float temp_896;
    bool temp_897;
    precise float temp_898;
    precise float temp_899;
    precise float temp_900;
    int temp_901;
    int temp_902;
    precise float temp_903;
    precise float temp_904;
    precise float temp_905;
    int temp_906;
    int temp_907;
    precise float temp_908;
    precise float temp_909;
    precise float temp_910;
    precise float temp_911;
    int temp_912;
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
    int temp_925;
    precise float temp_926;
    int temp_927;
    int temp_928;
    precise float temp_929;
    precise float temp_930;
    precise float temp_931;
    precise float temp_932;
    precise float temp_933;
    precise float temp_934;
    precise float temp_935;
    precise float temp_936;
    int temp_937;
    precise float temp_938;
    precise float temp_939;
    precise float temp_940;
    precise float temp_941;
    precise float temp_942;
    precise float temp_943;
    precise float temp_944;
    precise float temp_945;
    int temp_946;
    precise float temp_947;
    int temp_948;
    int temp_949;
    int temp_950;
    precise float temp_951;
    precise float temp_952;
    precise float temp_953;
    int temp_954;
    precise float temp_955;
    int temp_956;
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
    int temp_969;
    precise float temp_970;
    precise float temp_971;
    precise float temp_972;
    precise float temp_973;
    precise float temp_974;
    precise float temp_975;
    precise float temp_976;
    precise float temp_977;
    int temp_978;
    int temp_979;
    precise float temp_980;
    int temp_981;
    int temp_982;
    int temp_983;
    precise float temp_984;
    precise float temp_985;
    precise float temp_986;
    int temp_987;
    precise float temp_988;
    int temp_989;
    precise float temp_990;
    precise float temp_991;
    int temp_992;
    precise float temp_993;
    precise float temp_994;
    precise float temp_995;
    precise float temp_996;
    precise float temp_997;
    precise float temp_998;
    precise float temp_999;
    precise float temp_1000;
    precise float temp_1001;
    int temp_1002;
    int temp_1003;
    bool temp_1004;
    precise float temp_1005;
    precise float temp_1006;
    precise float temp_1007;
    precise float temp_1008;
    precise float temp_1009;
    precise float temp_1010;
    precise float temp_1011;
    precise float temp_1012;
    int temp_1013;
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
    int temp_1030;
    int temp_1031;
    int temp_1032;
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
    int temp_1047;
    int temp_1048;
    precise float temp_1049;
    precise float temp_1050;
    int temp_1051;
    int temp_1052;
    int temp_1053;
    int temp_1054;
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
    bool temp_1104;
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
    bool temp_1116;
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
    bool temp_1135;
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
    precise float temp_1153;
    precise float temp_1154;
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
    precise float temp_1188;
    precise float temp_1189;
    precise float temp_1190;
    precise float temp_1191;
    precise float temp_1192;
    int temp_1193;
    uint temp_1194;
    precise float temp_1195;
    bool temp_1196;
    bool temp_1197;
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
    precise float temp_1225;
    precise float temp_1226;
    precise float temp_1227;
    precise float temp_1228;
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
    precise float temp_1274;
    precise float temp_1275;
    precise float temp_1276;
    precise float temp_1277;
    precise float temp_1278;
    precise float temp_1279;
    precise float temp_1280;
    precise float temp_1281;
    precise float temp_1282;
    int temp_1283;
    int temp_1284;
    precise float temp_1285;
    int temp_1286;
    int temp_1287;
    int temp_1288;
    precise float temp_1289;
    precise float temp_1290;
    precise float temp_1291;
    int temp_1292;
    precise float temp_1293;
    int temp_1294;
    precise float temp_1295;
    int temp_1296;
    precise float temp_1297;
    precise float temp_1298;
    precise float temp_1299;
    precise float temp_1300;
    int temp_1301;
    int temp_1302;
    int temp_1303;
    int temp_1304;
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
    int temp_1316;
    int temp_1317;
    precise float temp_1318;
    precise float temp_1319;
    precise float temp_1320;
    precise float temp_1321;
    precise float temp_1322;
    precise float temp_1323;
    int temp_1324;
    int temp_1325;
    bool temp_1326;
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
    precise float temp_1349;
    precise float temp_1350;
    precise float temp_1351;
    precise float temp_1352;
    precise float temp_1353;
    precise float temp_1354;
    precise vec4 temp_1355;
    precise vec4 temp_1356;
    precise float temp_1357;
    bool temp_1358;
    precise float temp_1359;
    precise float temp_1360;
    precise float temp_1361;
    precise float temp_1362;
    precise float temp_1363;
    precise float temp_1364;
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
    precise float temp_1382;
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
    precise float temp_1394;
    precise float temp_1395;
    precise float temp_1396;
    precise float temp_1397;
    precise float temp_1398;
    precise float temp_1399;
    precise float temp_1400;
    precise float temp_1401;
    precise float temp_1402;
    precise float temp_1403;
    precise float temp_1404;
    precise float temp_1405;
    precise float temp_1406;
    precise float temp_1407;
    precise vec3 temp_1408;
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
    precise vec3 temp_1423;
    precise float temp_1424;
    precise float temp_1425;
    precise float temp_1426;
    precise float temp_1427;
    precise float temp_1428;
    precise float temp_1429;
    precise float temp_1430;
    precise float temp_1431;
    precise float temp_1432;
    precise float temp_1433;
    precise float temp_1434;
    precise float temp_1435;
    precise float temp_1436;
    precise float temp_1437;
    precise float temp_1438;
    precise float temp_1439;
    precise float temp_1440;
    bool temp_1441;
    precise float temp_1442;
    precise float temp_1443;
    precise float temp_1444;
    precise float temp_1445;
    precise float temp_1446;
    precise float temp_1447;
    precise float temp_1448;
    precise float temp_1449;
    precise float temp_1450;
    precise float temp_1451;
    precise float temp_1452;
    bool temp_1453;
    precise float temp_1454;
    precise float temp_1455;
    precise float temp_1456;
    precise float temp_1457;
    precise float temp_1458;
    precise float temp_1459;
    precise float temp_1460;
    int temp_1461;
    int temp_1462;
    precise float temp_1463;
    precise float temp_1464;
    precise float temp_1465;
    precise float temp_1466;
    precise float temp_1467;
    precise float temp_1468;
    precise float temp_1469;
    precise float temp_1470;
    precise float temp_1471;
    precise float temp_1472;
    precise float temp_1473;
    precise float temp_1474;
    precise float temp_1475;
    precise float temp_1476;
    precise float temp_1477;
    precise float temp_1478;
    precise float temp_1479;
    precise float temp_1480;
    precise float temp_1481;
    precise float temp_1482;
    precise float temp_1483;
    precise float temp_1484;
    precise float temp_1485;
    precise vec3 temp_1486;
    precise vec3 temp_1487;
    precise float temp_1488;
    precise float temp_1489;
    precise float temp_1490;
    int temp_1491;
    precise float temp_1492;
    precise float temp_1493;
    precise float temp_1494;
    precise float temp_1495;
    precise vec3 temp_1496;
    precise float temp_1497;
    precise vec3 temp_1498;
    precise vec3 temp_1499;
    precise vec3 temp_1500;
    precise float temp_1501;
    precise float temp_1502;
    precise float temp_1503;
    precise float temp_1504;
    precise float temp_1505;
    int temp_1506;
    int temp_1507;
    int temp_1508;
    int temp_1509;
    int temp_1510;
    temp_1326 = false;
    temp_1197 = false;
    temp_1196 = false;
    temp_897 = false;
    temp_784 = false;
    temp_769 = false;
    temp_790 = false;
    temp_789 = false;
    temp_697 = false;
    temp_696 = false;
    temp_0 = in_attr6.x;
    temp_1 = in_attr6.y;
    temp_2 = gl_FragCoord.x * fp_c3.data[18].z;
    temp_3 = gl_FragCoord.y * fp_c3.data[18].w;
    temp_4 = texture(fp_t_tcb_20, vec2(temp_2, temp_3)).xyzw;
    temp_5 = temp_4.x;
    temp_6 = temp_4.y;
    temp_7 = textureGather(fp_t_tcb_3A, vec2(fma(0.25, fp_c3.data[18].z, temp_2), fma(0.25, fp_c3.data[18].w, temp_3)), 0).xzw;
    temp_8 = texture(fp_t_tcb_A, vec2(temp_0, temp_1)).xy;
    temp_9 = in_attr3.y;
    temp_10 = in_attr3.z;
    temp_11 = in_attr3.x;
    temp_12 = fp_c3.data[17].x * -2.0;
    temp_13 = fma(fp_c3.data[7].z, 0.5, temp_2 + -0.5);
    temp_14 = fma(fp_c3.data[8].z, -0.5, temp_3 + -0.5);
    temp_15 = temp_12 * temp_13;
    temp_16 = fp_c3.data[17].y * 2.0;
    temp_17 = temp_16 * temp_14;
    temp_18 = fma(fp_c4.data[4].z, fp_c3.data[2].z, fma(fp_c4.data[4].x, fp_c3.data[2].x, fp_c4.data[4].y * fp_c3.data[2].y)) + fp_c3.data[2].w + fma(temp_10, fp_c3.data[2].z, fma(temp_11, fp_c3.data[2].x, temp_9 * fp_c3.data[2].y));
    temp_19 = fma(fp_c4.data[4].z, fp_c3.data[0].z, fma(fp_c4.data[4].x, fp_c3.data[0].x, fp_c4.data[4].y * fp_c3.data[0].y)) + fp_c3.data[0].w + fma(temp_10, fp_c3.data[0].z, fma(temp_11, fp_c3.data[0].x, temp_9 * fp_c3.data[0].y));
    temp_20 = temp_9 + fp_c4.data[4].y;
    temp_21 = fma(fp_c4.data[4].z, fp_c3.data[1].z, fma(fp_c4.data[4].x, fp_c3.data[1].x, fp_c4.data[4].y * fp_c3.data[1].y)) + fp_c3.data[1].w + fma(temp_10, fp_c3.data[1].z, fma(temp_11, fp_c3.data[1].x, temp_9 * fp_c3.data[1].y));
    temp_22 = min((-(temp_18)), temp_6) > max(temp_5, fp_c3.data[14].x) ? (-(temp_20)) + (temp_4.z + fp_c3.data[12].w) : 0.0;
    temp_23 = temp_22 > 0.0;
    temp_24 = floatBitsToInt(fp_c4.data[8].y) & 0xC0000000;
    temp_25 = (floatBitsToInt(fp_c4.data[8].z) & 0xC0000000) != 0x80000000;
    temp_26 = (floatBitsToInt(fp_c4.data[8].y) & 0xFFFFF) + floatBitsToInt(fp_c5.data[46].w);
    temp_27 = !temp_25 ? intBitsToFloat((floatBitsToInt(fp_c4.data[8].z) & 0xFFFFF) + floatBitsToInt(fp_c5.data[46].w)) : 0.0;
    temp_28 = floatBitsToInt(temp_27) << 5;
    temp_29 = intBitsToFloat(temp_26);
    temp_30 = temp_27;
    temp_31 = intBitsToFloat(temp_24);
    temp_32 = temp_1;
    temp_33 = temp_6;
    if (!temp_23)
    {
        temp_29 = fp_c6.data[5].x;
        temp_30 = fp_c6.data[5].y;
        temp_31 = fp_c6.data[5].z;
    }
    temp_34 = temp_29;
    temp_35 = temp_30;
    temp_36 = temp_31;
    temp_37 = temp_34;
    temp_38 = temp_35;
    temp_39 = temp_36;
    if (!(!temp_23))
    {
        temp_40 = int(trunc(min(max(0.0, temp_4.w), 4.5999999))) << 5;
        temp_41 = temp_22 * (1.0 / (-(fp_c6.data[23].y))) * fp_c6.data[(int(uint(temp_40) >> 4)) + 46].x;
        temp_37 = exp2(temp_41 * (-(fp_c6.data[(int(uint(temp_40) >> 4)) + 45].x))) * fp_c6.data[5].x;
        temp_38 = exp2(temp_41 * (-(fp_c6.data[(int(uint(temp_40) >> 4)) + 45].y))) * fp_c6.data[5].y;
        temp_39 = exp2(temp_41 * (-(fp_c6.data[(int(uint(temp_40) >> 4)) + 45].z))) * fp_c6.data[5].z;
    }
    temp_42 = temp_37;
    temp_43 = temp_38;
    temp_44 = temp_39;
    temp_45 = temp_28 + 24;
    temp_46 = !(temp_24 != 0x80000000) ? (temp_26 << 5) + 16 : 16;
    temp_47 = temp_28 + 16;
    temp_48 = uintBitsToFloat(fp_s0.data[int(uint(temp_45) >> 2)]);
    temp_49 = uintBitsToFloat(fp_s0.data[int(uint(temp_45 + 4) >> 2)]);
    temp_50 = uintBitsToFloat(fp_s0.data[int(uint(temp_46) >> 2)]);
    temp_51 = uintBitsToFloat(fp_s0.data[int(uint(temp_46 + 4) >> 2)]);
    temp_52 = uintBitsToFloat(fp_s0.data[int(uint(temp_47) >> 2)]);
    temp_53 = fma(temp_7.z, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_54 = fma(temp_7.y, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_55 = fma(temp_7.x, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_56 = temp_17 * (-(temp_53));
    temp_57 = temp_15 * (-(temp_53));
    temp_58 = temp_53 + (-(temp_55));
    temp_59 = fma(temp_17, (-(temp_54)), (-(temp_56)));
    temp_60 = temp_53 + (-(temp_54));
    temp_61 = fma(temp_12 * (temp_13 + fp_c3.data[18].z), (-(temp_54)), (-(temp_57)));
    temp_62 = fma(temp_16 * (temp_14 + fp_c3.data[18].w), (-(temp_55)), (-(temp_56)));
    temp_63 = fma(temp_15, (-(temp_55)), (-(temp_57)));
    temp_64 = fma(temp_60, temp_62, (-(temp_59 * temp_58)));
    temp_65 = temp_11 + fp_c4.data[4].x;
    temp_66 = fma(temp_59, temp_63, (-(temp_61 * temp_62)));
    temp_67 = temp_10 + fp_c4.data[4].z;
    temp_68 = in_attr2.z;
    temp_69 = in_attr5.z;
    temp_70 = in_attr14.y;
    temp_71 = in_attr14.x;
    temp_72 = 1.0 / (fma(temp_67, fp_c3.data[0x31A].z, fma(temp_65, fp_c3.data[0x31A].x, temp_20 * fp_c3.data[0x31A].y)) + fp_c3.data[0x31A].w);
    temp_73 = fma(temp_61, temp_58, (-(temp_60 * temp_63)));
    temp_74 = in_attr2.x;
    temp_75 = in_attr2.y;
    temp_76 = uintBitsToFloat(fp_s1.data[20]);
    temp_77 = uintBitsToFloat(fp_s1.data[21]);
    temp_78 = uintBitsToFloat(fp_s1.data[22]);
    temp_79 = in_attr5.x;
    temp_80 = in_attr5.y;
    temp_81 = uintBitsToFloat(fp_s1.data[24]);
    temp_82 = uintBitsToFloat(fp_s1.data[25]);
    temp_83 = uintBitsToFloat(fp_s1.data[26]);
    temp_84 = inversesqrt(fma(temp_66, temp_66, fma(temp_64, temp_64, temp_73 * temp_73)));
    temp_85 = temp_73 * temp_84;
    temp_86 = temp_64 * temp_84;
    temp_87 = temp_66 * temp_84;
    temp_88 = uintBitsToFloat(fp_s1.data[16]);
    temp_89 = uintBitsToFloat(fp_s1.data[17]);
    temp_90 = uintBitsToFloat(fp_s1.data[18]);
    temp_91 = uintBitsToFloat(fp_s1.data[12]);
    temp_92 = uintBitsToFloat(fp_s1.data[13]);
    temp_93 = uintBitsToFloat(fp_s1.data[14]);
    temp_94 = fma(temp_8.x, 2.00787401, -1.00787401);
    temp_95 = fma(temp_74, temp_80, (-(temp_75 * temp_79)));
    temp_96 = fma(temp_75, temp_69, (-(temp_68 * temp_80)));
    temp_97 = fma(temp_8.y, 2.00787401, -1.00787401);
    temp_98 = fma(temp_68, temp_79, (-(temp_74 * temp_69)));
    temp_99 = fma(temp_80, temp_95, (-(temp_69 * temp_98)));
    temp_100 = fma(temp_79, temp_98, (-(temp_80 * temp_96)));
    temp_101 = in_attr4.x * temp_97;
    temp_102 = 0 != floatBitsToInt(temp_49) || 0 != floatBitsToInt(temp_48);
    temp_103 = 0 != floatBitsToInt(temp_51) || 0 != floatBitsToInt(temp_50);
    temp_104 = temp_67 + (-(fp_c6.data[57].y));
    temp_105 = temp_104 * fp_c6.data[58].y;
    temp_106 = temp_104;
    temp_107 = temp_98;
    temp_108 = temp_50;
    temp_109 = temp_51;
    temp_110 = temp_71;
    temp_111 = 0.0;
    temp_112 = temp_71;
    temp_113 = temp_71;
    temp_114 = temp_94;
    temp_115 = temp_77;
    temp_116 = temp_82;
    temp_117 = temp_81;
    temp_118 = temp_83;
    temp_119 = floatBitsToInt(temp_105);
    if (temp_102)
    {
        temp_106 = 1.40129846E-45;
    }
    temp_120 = temp_106;
    temp_121 = fma(temp_69, temp_96, (-(temp_79 * temp_95)));
    temp_122 = 0.0;
    temp_123 = 1.0;
    temp_124 = 1.0;
    temp_125 = 1.0;
    temp_126 = 1.0;
    temp_127 = temp_120;
    if (temp_103)
    {
        temp_128 = texture(sampler2D(uvec2(uint(int(min(uint(floatBitsToInt(temp_50) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_50) >> 20, 0xFFFu))) << 20), 0u)), vec2(temp_71, temp_70)).xy;
        temp_124 = temp_128.x;
        temp_125 = temp_128.y;
    }
    temp_129 = temp_124;
    temp_130 = temp_125;
    temp_131 = 0.0;
    if (temp_102)
    {
        temp_132 = texture(sampler2DArray(uvec2(uint(int(min(uint(floatBitsToInt(temp_52) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_52) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_71, temp_70, float(floatBitsToInt(temp_120)))).x;
        temp_131 = temp_132;
    }
    temp_133 = temp_131;
    temp_134 = temp_120;
    temp_135 = temp_71;
    temp_136 = intBitsToFloat(undef);
    if (temp_102)
    {
        temp_137 = texture(sampler2DArray(uvec2(uint(int(min(uint(floatBitsToInt(temp_48) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_48) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_71, temp_70, float(floatBitsToInt(temp_120)))).xyz;
        temp_134 = temp_137.x;
        temp_135 = temp_137.y;
        temp_136 = temp_137.z;
    }
    temp_138 = temp_134;
    temp_139 = temp_135;
    temp_140 = temp_136;
    temp_141 = 0 != int(fp_s0.data[int(uint(temp_47 + 4) >> 2)]) || 0 != floatBitsToInt(temp_52);
    temp_142 = (0 != floatBitsToInt(temp_49) || 0 != floatBitsToInt(temp_48)) && temp_141;
    temp_143 = fma(temp_100, temp_100, fma(temp_99, temp_99, temp_121 * temp_121));
    temp_144 = temp_143;
    temp_145 = temp_141;
    temp_146 = 0.0;
    temp_147 = temp_71;
    temp_148 = intBitsToFloat(undef);
    temp_149 = 0.0;
    if (temp_142)
    {
        temp_150 = texture(sampler2DArray(uvec2(uint(int(min(uint(floatBitsToInt(temp_48) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_48) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_71, temp_70, float(0))).xyz;
        temp_146 = temp_150.x;
        temp_147 = temp_150.y;
        temp_148 = temp_150.z;
    }
    temp_151 = temp_146;
    temp_152 = temp_147;
    temp_153 = temp_148;
    if (!temp_142)
    {
        temp_107 = 0.0;
        temp_144 = 0.0;
    }
    temp_154 = temp_107;
    temp_155 = temp_144;
    temp_156 = temp_154;
    temp_157 = temp_155;
    temp_158 = 0.0;
    temp_159 = temp_154;
    temp_160 = temp_155;
    if (temp_142)
    {
        temp_161 = texture(sampler2DArray(uvec2(uint(int(min(uint(floatBitsToInt(temp_52) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_52) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_71, temp_70, float(0))).xyz;
        temp_156 = temp_161.x;
        temp_157 = temp_161.y;
        temp_158 = temp_161.z;
    }
    temp_162 = temp_156;
    temp_163 = temp_157;
    temp_164 = temp_158;
    temp_165 = sqrt(clamp((-(fma(temp_94, temp_94, temp_97 * temp_97))) + 1.0, 0.0, 1.0));
    temp_166 = intBitsToFloat(undef);
    if (!temp_142)
    {
        temp_108 = 0.0;
        temp_109 = 0.0;
        temp_166 = 0.0;
    }
    temp_167 = temp_108;
    temp_168 = temp_109;
    temp_169 = temp_166;
    temp_170 = 2.80259693E-45;
    temp_171 = temp_71;
    temp_172 = intBitsToFloat(undef);
    temp_173 = temp_167;
    temp_174 = temp_168;
    temp_175 = temp_169;
    if (temp_142)
    {
        temp_176 = texture(sampler2DArray(uvec2(uint(int(min(uint(floatBitsToInt(temp_48) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_48) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_71, temp_70, float(2))).xyz;
        temp_170 = temp_176.x;
        temp_171 = temp_176.y;
        temp_172 = temp_176.z;
    }
    temp_177 = temp_170;
    temp_178 = temp_171;
    temp_179 = temp_172;
    temp_180 = temp_167;
    temp_181 = temp_168;
    temp_182 = temp_169;
    if (temp_142)
    {
        temp_183 = texture(sampler2DArray(uvec2(uint(int(min(uint(floatBitsToInt(temp_52) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_52) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_71, temp_70, float(2))).xyz;
        temp_180 = temp_183.x;
        temp_181 = temp_183.y;
        temp_182 = temp_183.z;
    }
    temp_184 = temp_180;
    temp_185 = temp_181;
    temp_186 = temp_182;
    temp_187 = texture(fp_t_tcb_38, vec2((fma(temp_67, fp_c3.data[0x317].z, fma(temp_65, fp_c3.data[0x317].x, temp_20 * fp_c3.data[0x317].y)) + fp_c3.data[0x317].w) * temp_72, (fma(temp_67, fp_c3.data[0x318].z, fma(temp_65, fp_c3.data[0x318].x, temp_20 * fp_c3.data[0x318].y)) + fp_c3.data[0x318].w) * temp_72)).x;
    temp_188 = texture(fp_t_tcb_C, vec2(temp_0, temp_1)).z;
    temp_189 = texture(fp_t_tcb_12, vec2(temp_0, temp_1)).x;
    temp_190 = texture(fp_t_tcb_28, vec2(temp_2, temp_3)).yz;
    temp_191 = texture(fp_t_tcb_8, vec2(temp_0, temp_1)).xyzw;
    temp_192 = temp_191.x;
    temp_193 = temp_191.y;
    temp_194 = temp_191.z;
    temp_195 = temp_121 * inversesqrt(temp_143);
    temp_196 = fma(temp_75, temp_165, fma(temp_80, temp_94, temp_98 * temp_101));
    temp_197 = temp_99 * inversesqrt(temp_143);
    temp_198 = fma(temp_74, temp_165, fma(temp_79, temp_94, temp_96 * temp_101));
    temp_199 = temp_100 * inversesqrt(temp_143);
    temp_200 = fma(temp_68, temp_165, fma(temp_69, temp_94, temp_95 * temp_101));
    temp_201 = fma(temp_200, temp_199, fma(temp_198, temp_197, temp_196 * temp_195));
    temp_202 = ((gl_FrontFacing ? -1 : 0) & 1) != 0 ? 0.0 : 2.0;
    temp_203 = temp_195 * temp_202;
    temp_204 = temp_197 * temp_202;
    temp_205 = fma((-(temp_203)), temp_201, temp_196);
    temp_206 = temp_199 * temp_202;
    temp_207 = fma((-(temp_204)), temp_201, temp_198);
    temp_208 = fma((-(temp_206)), temp_201, temp_200);
    temp_209 = inversesqrt(fma(temp_208, temp_208, fma(temp_207, temp_207, temp_205 * temp_205)));
    temp_210 = fp_c6.data[34].y * 0.282094806;
    temp_211 = fma(temp_91, temp_210, temp_42 * fp_c6.data[34].x);
    temp_212 = fma(temp_92, temp_210, temp_43 * fp_c6.data[34].x);
    temp_213 = fma(temp_93, temp_210, temp_44 * fp_c6.data[34].x);
    temp_214 = temp_210;
    temp_215 = 1.0;
    if (!temp_102)
    {
        temp_214 = 0.0;
        temp_32 = 0.0;
    }
    temp_216 = temp_214;
    temp_217 = temp_32;
    temp_218 = temp_207 * temp_209;
    temp_219 = temp_205 * temp_209;
    temp_220 = in_attr2.x;
    temp_221 = temp_216;
    temp_222 = temp_217;
    if (temp_103)
    {
        temp_123 = temp_129;
    }
    temp_223 = temp_123;
    if (temp_103)
    {
        temp_126 = temp_130;
    }
    temp_224 = temp_126;
    if (temp_102)
    {
        temp_122 = temp_133;
    }
    temp_225 = temp_122;
    temp_226 = temp_225;
    if (temp_102)
    {
        temp_127 = temp_138;
    }
    temp_227 = temp_127;
    temp_228 = temp_227;
    if (temp_102)
    {
        temp_110 = temp_139;
    }
    temp_229 = temp_110;
    temp_230 = temp_229;
    temp_231 = temp_140;
    if (temp_142)
    {
        temp_111 = temp_151;
    }
    temp_232 = temp_111;
    if (temp_142)
    {
        temp_112 = temp_152;
    }
    temp_233 = temp_112;
    temp_234 = temp_233;
    temp_235 = temp_153;
    if (temp_142)
    {
        temp_159 = temp_162;
    }
    temp_236 = temp_159;
    if (temp_142)
    {
        temp_160 = temp_163;
    }
    temp_237 = temp_160;
    if (temp_142)
    {
        temp_149 = temp_164;
    }
    temp_238 = temp_149;
    if (temp_142)
    {
        temp_113 = temp_178;
    }
    temp_239 = temp_113;
    temp_240 = temp_239;
    temp_241 = temp_179;
    if (temp_142)
    {
        temp_173 = temp_184;
    }
    temp_242 = temp_173;
    if (temp_142)
    {
        temp_174 = temp_185;
    }
    temp_243 = temp_174;
    if (temp_142)
    {
        temp_175 = temp_186;
    }
    temp_244 = temp_175;
    temp_245 = temp_192;
    temp_246 = temp_193;
    if (temp_102)
    {
        temp_228 = fma(temp_227, 2.0, -1.0);
        temp_114 = temp_225 * 2.0;
        temp_230 = fma(temp_229, 2.0, -1.0);
    }
    temp_247 = temp_228;
    temp_248 = temp_114;
    temp_249 = temp_230;
    temp_250 = fma(temp_223 + -1.0, fp_c6.data[68].y, 1.0);
    if (temp_102)
    {
        temp_215 = fma(temp_140, 2.0, -1.0);
        temp_221 = temp_247 * temp_248;
    }
    temp_251 = temp_215;
    temp_252 = temp_221;
    if (!temp_102)
    {
        temp_231 = 0.0;
    }
    temp_253 = temp_231;
    temp_254 = temp_253;
    if (temp_102)
    {
        temp_222 = temp_249 * temp_248;
        temp_254 = temp_251 * temp_248;
    }
    temp_255 = temp_222;
    temp_256 = temp_254;
    temp_257 = temp_208 * temp_209;
    temp_258 = temp_91 * temp_252;
    temp_259 = fma(temp_78, temp_255, fma(temp_93, temp_225, temp_90 * temp_252));
    temp_260 = temp_93 * temp_256;
    temp_261 = temp_259;
    temp_262 = temp_258;
    temp_263 = temp_255;
    temp_264 = temp_256;
    temp_265 = temp_257;
    temp_266 = floatBitsToInt(temp_260);
    temp_267 = temp_257;
    temp_268 = temp_257;
    if (temp_142)
    {
        temp_261 = 4.0;
    }
    temp_269 = temp_261;
    temp_270 = fma(temp_77, temp_255, fma(temp_92, temp_225, temp_89 * temp_252));
    temp_271 = fma(temp_78, temp_225, temp_93 * temp_255);
    temp_272 = temp_270;
    temp_273 = temp_271;
    temp_274 = temp_269;
    if (temp_142)
    {
        temp_115 = fma(temp_232, temp_269, -2.0);
        temp_234 = fma(temp_233, temp_269, -2.0);
    }
    temp_275 = temp_115;
    temp_276 = temp_234;
    temp_277 = temp_276;
    if (!temp_142)
    {
        temp_116 = 0.0;
        temp_117 = 0.0;
        temp_262 = 0.0;
        temp_272 = 0.0;
        temp_118 = 0.0;
    }
    temp_278 = temp_116;
    temp_279 = temp_117;
    temp_280 = temp_262;
    temp_281 = temp_272;
    temp_282 = temp_118;
    temp_283 = temp_279;
    temp_284 = temp_278;
    temp_285 = temp_280;
    temp_286 = temp_281;
    temp_287 = temp_282;
    if (temp_142)
    {
        temp_283 = temp_236 * temp_275;
    }
    temp_288 = temp_283;
    if (!temp_142)
    {
        temp_263 = 0.0;
    }
    temp_289 = temp_263;
    temp_290 = temp_289;
    if (temp_142)
    {
        temp_284 = temp_237 * temp_275;
        temp_285 = temp_236 * temp_276;
        temp_286 = temp_237 * temp_276;
        temp_290 = temp_238 * temp_276;
        temp_287 = temp_238 * temp_275;
    }
    temp_291 = temp_284;
    temp_292 = temp_285;
    temp_293 = temp_286;
    temp_294 = temp_290;
    temp_295 = temp_287;
    temp_296 = temp_293;
    temp_297 = temp_294;
    if (temp_142)
    {
        temp_277 = fma(temp_153, temp_269, -2.0);
    }
    temp_298 = temp_277;
    if (!temp_142)
    {
        temp_226 = 0.0;
    }
    temp_299 = temp_226;
    temp_300 = fma(temp_236, fp_c6.data[56].y, fma(temp_81, temp_256, fma(temp_76, temp_255, fma(temp_91, temp_225, temp_88 * temp_252))) * 0.282094806);
    temp_301 = temp_299;
    if (temp_142)
    {
        temp_301 = temp_236 * temp_298;
    }
    temp_302 = temp_301;
    if (!temp_142)
    {
        temp_235 = 0.0;
    }
    temp_303 = temp_235;
    temp_304 = temp_303;
    if (temp_142)
    {
        temp_304 = temp_237 * temp_298;
    }
    temp_305 = temp_304;
    if (!temp_142)
    {
        temp_264 = 0.0;
    }
    temp_306 = temp_264;
    temp_307 = temp_306;
    if (temp_142)
    {
        temp_307 = temp_238 * temp_298;
    }
    temp_308 = temp_307;
    temp_309 = fma(temp_237, fp_c6.data[56].y, fma(temp_82, temp_256, temp_270) * 0.282094806);
    temp_310 = fma(temp_291, fp_c6.data[56].y, fma(temp_89, temp_225, temp_92 * temp_252) * 0.282094806);
    temp_311 = temp_219 * fp_c3.data[13].y;
    temp_312 = fma(temp_257, fp_c3.data[11].z, fma(temp_218, fp_c3.data[11].x, temp_219 * fp_c3.data[11].y));
    temp_313 = fma(temp_288, fp_c6.data[56].y, fma(temp_88, temp_225, temp_258) * 0.282094806);
    temp_314 = fma(temp_257, fp_c3.data[12].z, fma(temp_218, fp_c3.data[12].x, temp_219 * fp_c3.data[12].y));
    temp_315 = fma(temp_292, fp_c6.data[56].y, fma(temp_76, temp_225, temp_91 * temp_255) * 0.282094806);
    temp_316 = fma(temp_302, fp_c6.data[56].y, fma(temp_81, temp_225, temp_91 * temp_256) * 0.282094806);
    temp_317 = fma(temp_257, fp_c3.data[13].z, fma(temp_218, fp_c3.data[13].x, temp_311));
    temp_318 = fma(fma(temp_87, fp_c3.data[11].z, fma(temp_86, fp_c3.data[11].x, temp_85 * fp_c3.data[11].y)) + (-(temp_312)), fp_c6.data[67].w, temp_312);
    temp_319 = fma(temp_87, fp_c3.data[13].z, fma(temp_86, fp_c3.data[13].x, temp_85 * fp_c3.data[13].y)) + (-(temp_317));
    temp_320 = fma(fma(temp_87, fp_c3.data[12].z, fma(temp_86, fp_c3.data[12].x, temp_85 * fp_c3.data[12].y)) + (-(temp_314)), fp_c6.data[67].w, temp_314);
    temp_321 = fma(temp_305, fp_c6.data[56].y, fma(temp_82, temp_225, temp_92 * temp_256) * 0.282094806);
    temp_322 = fma(temp_319, fp_c6.data[67].w, temp_317);
    temp_323 = fma((-(temp_320)), fp_c6.data[23].y, (-(temp_318 * fp_c6.data[23].x)));
    temp_324 = in_attr2.y;
    temp_325 = fma(temp_238, fp_c6.data[56].y, fma(temp_83, temp_256, temp_259) * 0.282094806);
    temp_326 = temp_323;
    temp_327 = temp_311;
    temp_328 = temp_308;
    temp_329 = temp_319;
    temp_330 = temp_317;
    if (temp_142)
    {
        temp_326 = fma(temp_177, temp_269, -2.0);
    }
    temp_331 = temp_326;
    temp_332 = fma(temp_90, temp_225, temp_93 * temp_252) * 0.282094806;
    temp_333 = fma(temp_293, fp_c6.data[56].y, fma(temp_77, temp_225, temp_92 * temp_255) * 0.282094806);
    temp_334 = fma(temp_294, fp_c6.data[56].y, temp_271 * 0.282094806);
    temp_335 = temp_332;
    temp_336 = temp_331;
    if (!temp_142)
    {
        temp_296 = 0.0;
    }
    temp_337 = temp_296;
    temp_338 = temp_337;
    if (temp_142)
    {
        temp_297 = fma(temp_179, temp_269, -2.0);
        temp_338 = temp_242 * temp_331;
    }
    temp_339 = temp_297;
    temp_340 = temp_338;
    if (!temp_142)
    {
        temp_327 = 0.0;
    }
    temp_341 = temp_327;
    temp_342 = fma(temp_295, fp_c6.data[56].y, temp_332);
    temp_343 = temp_341;
    if (!temp_142)
    {
        temp_273 = 0.0;
    }
    temp_344 = temp_273;
    temp_345 = temp_344;
    if (temp_142)
    {
        temp_343 = temp_243 * temp_331;
    }
    temp_346 = temp_343;
    temp_347 = fma(temp_308, fp_c6.data[56].y, fma(temp_83, temp_225, temp_260) * 0.282094806);
    if (temp_142)
    {
        temp_345 = temp_244 * temp_331;
    }
    temp_348 = temp_345;
    if (!temp_142)
    {
        temp_335 = 0.0;
    }
    temp_349 = temp_335;
    temp_350 = temp_349;
    if (temp_142)
    {
        temp_328 = fma(temp_239, temp_269, -2.0);
        temp_350 = temp_242 * temp_339;
    }
    temp_351 = temp_328;
    temp_352 = temp_350;
    temp_353 = fma(temp_211, temp_340, temp_313);
    if (!temp_142)
    {
        temp_329 = 0.0;
    }
    temp_354 = temp_329;
    temp_355 = temp_354;
    if (temp_142)
    {
        temp_355 = temp_243 * temp_339;
    }
    temp_356 = temp_355;
    if (!temp_142)
    {
        temp_241 = 0.0;
    }
    temp_357 = temp_241;
    temp_358 = temp_357;
    if (temp_142)
    {
        temp_358 = temp_244 * temp_339;
    }
    temp_359 = temp_358;
    temp_360 = fma(temp_212, temp_346, temp_310);
    if (!temp_142)
    {
        temp_336 = 0.0;
    }
    temp_361 = temp_336;
    temp_362 = fma(temp_213, temp_348, temp_342);
    temp_363 = temp_361;
    if (temp_142)
    {
        temp_363 = temp_242 * temp_351;
    }
    temp_364 = temp_363;
    temp_365 = fma(temp_211, temp_352, temp_316);
    if (!temp_142)
    {
        temp_240 = 0.0;
    }
    temp_366 = temp_240;
    temp_367 = temp_366;
    if (temp_142)
    {
        temp_367 = temp_243 * temp_351;
    }
    temp_368 = temp_367;
    if (!temp_142)
    {
        temp_274 = 0.0;
    }
    temp_369 = temp_274;
    temp_370 = fma(temp_212, temp_356, temp_321);
    temp_371 = temp_369;
    if (temp_142)
    {
        temp_371 = temp_244 * temp_351;
    }
    temp_372 = temp_371;
    temp_373 = fma(temp_213, temp_359, temp_347);
    temp_374 = fma(temp_211, temp_364, temp_315);
    temp_375 = fma(temp_212, temp_368, temp_333);
    temp_376 = fma(temp_213, temp_372, temp_334);
    temp_377 = fma(temp_211, temp_242, temp_300);
    temp_378 = fma(temp_68, temp_199, fma(temp_220, temp_197, temp_324 * temp_195));
    temp_379 = fma(temp_213, temp_244, temp_325);
    temp_380 = fma(temp_212, temp_243, temp_309);
    temp_381 = max(sqrt(fma(temp_374, temp_374, fma(temp_365, temp_365, temp_353 * temp_353))), 9.99999975E-06);
    temp_382 = fma(exp2(log2(abs(clamp(fma((-(temp_322)), fp_c6.data[23].z, temp_323), 0.0, 1.0))) * fp_c6.data[67].z), (-(fp_c6.data[67].x)) + fp_c6.data[67].y, fp_c6.data[67].x);
    temp_383 = temp_379 * 0.282094985;
    temp_384 = max(sqrt(fma(temp_375, temp_375, fma(temp_370, temp_370, temp_360 * temp_360))), 9.99999975E-06);
    temp_385 = temp_380 * 0.282094985;
    temp_386 = fma(temp_320, temp_382, temp_20);
    temp_387 = max(sqrt(fma(temp_376, temp_376, fma(temp_373, temp_373, temp_362 * temp_362))), 9.99999975E-06);
    temp_388 = temp_377 * 0.282094985;
    temp_389 = fma(temp_322, temp_382, temp_67);
    temp_390 = temp_387 * 0.162867993;
    temp_391 = temp_381 * 0.162867993;
    temp_392 = temp_384 * 0.162867993;
    temp_393 = (temp_325 + (temp_300 + temp_309)) * 0.282094806;
    temp_394 = temp_388 + temp_391;
    temp_395 = temp_385 + temp_392;
    temp_396 = temp_383 + temp_390;
    temp_397 = temp_393 > 0.0;
    temp_398 = fma(temp_318, temp_382, temp_65);
    temp_399 = fma(textureLod(fp_t_tcb_2A, vec3((temp_65 + (-(fp_c6.data[57].x))) * fp_c6.data[58].x, temp_105, float(int(clamp(uint(max(roundEven(fp_c6.data[58].w + 1.0), 0.0)), 0u, 0xFFFFu)))), 0.0).x, fp_c6.data[58].z, fp_c6.data[57].z);
    temp_400 = clamp(temp_391 * (1.0 / max(temp_388, 9.99999975E-06)), 0.0, 1.0);
    temp_401 = clamp(temp_392 * (1.0 / max(temp_385, 9.99999975E-06)), 0.0, 1.0);
    temp_402 = temp_399 + -0.100000001;
    temp_403 = temp_401;
    temp_404 = temp_402;
    temp_405 = 2.0;
    temp_406 = temp_400;
    temp_407 = temp_399;
    temp_408 = temp_381;
    if (!temp_397)
    {
        temp_403 = temp_314;
        temp_404 = temp_317;
        temp_405 = temp_312;
        temp_406 = 0.0;
    }
    temp_409 = temp_403;
    temp_410 = temp_404;
    temp_411 = temp_405;
    temp_412 = temp_406;
    temp_413 = temp_409;
    temp_414 = temp_410;
    temp_415 = temp_411;
    temp_416 = temp_412;
    if (!(!temp_397))
    {
        temp_417 = temp_342 + (temp_313 + temp_310);
        temp_418 = temp_347 + (temp_316 + temp_321);
        temp_419 = 1.0 / temp_393 * 0.488602519;
        temp_420 = temp_417 * temp_419;
        temp_421 = temp_418 * temp_419;
        temp_422 = (temp_334 + (temp_315 + temp_333)) * temp_419;
        temp_423 = fma(temp_422, temp_422, fma(temp_421, temp_421, temp_420 * temp_420));
        temp_424 = sqrt(temp_423) > 0.0;
        temp_425 = temp_399;
        temp_426 = temp_419;
        temp_427 = temp_417;
        temp_428 = temp_418;
        temp_408 = temp_420;
        temp_416 = sqrt(temp_423);
        if (temp_424)
        {
            temp_425 = inversesqrt(temp_423);
        }
        temp_429 = temp_425;
        if (!temp_424)
        {
            temp_426 = temp_314;
            temp_427 = temp_317;
            temp_428 = temp_312;
        }
        temp_430 = temp_426;
        temp_431 = temp_427;
        temp_432 = temp_428;
        temp_433 = temp_432;
        temp_434 = temp_430;
        temp_435 = temp_431;
        if (temp_424)
        {
            temp_407 = temp_429;
        }
        temp_436 = temp_407;
        if (temp_424)
        {
            temp_433 = temp_421 * temp_436;
        }
        temp_437 = temp_433;
        temp_415 = temp_437;
        if (temp_424)
        {
            temp_434 = temp_420 * temp_436;
            temp_435 = temp_422 * temp_436;
        }
        temp_438 = temp_434;
        temp_439 = temp_435;
        temp_413 = temp_438;
        temp_414 = temp_439;
    }
    temp_440 = temp_413;
    temp_441 = temp_414;
    temp_442 = temp_415;
    temp_443 = temp_408;
    temp_444 = temp_416;
    temp_445 = temp_5 != 0.0;
    temp_446 = clamp((temp_388 + (-(temp_391))) * (1.0 / temp_394), 0.0, 1.0);
    temp_447 = ((-(clamp(((-(temp_20)) + temp_402) * 5.0, 0.0, 1.0))) + 1.0) * fp_c6.data[55].x * fp_c5.data[50].z;
    temp_448 = temp_440 * 0.325735092;
    temp_449 = !(temp_5 < (-(temp_18)) && temp_445 || temp_6 > (-(temp_18)) && !temp_445) ? 0.0 : 1.0;
    temp_450 = clamp(max(max(0.0, temp_447), max(max(0.0, temp_190.x), fp_c6.data[55].y)) + fp_c6.data[55].w, 0.0, 1.0);
    temp_451 = temp_450 * ((-(temp_449)) + 1.0);
    temp_452 = temp_190.y * 6.28318548 * 0.159154937;
    temp_453 = clamp(fma(temp_451, 1.81818175, -0.818181753), 0.0, 1.0) * 0.5;
    temp_454 = temp_441 * 0.325735092;
    temp_455 = temp_447 * fp_c6.data[55].z;
    temp_456 = fma(temp_453, (-(temp_218)) + fma((-(temp_204)), temp_378, temp_220), temp_218);
    temp_457 = fma(temp_453, (-(temp_257)) + fma((-(temp_206)), temp_378, temp_68), temp_257);
    temp_458 = fma(temp_453, (-(temp_219)) + fma((-(temp_203)), temp_378, temp_324), temp_219);
    temp_459 = fma(temp_458, (-(fp_c3.data[0].y)), (-(temp_456 * (-(fp_c3.data[1].y)))));
    temp_460 = fma(temp_456, (-(fp_c3.data[2].y)), (-(temp_457 * (-(fp_c3.data[0].y)))));
    temp_461 = fma(temp_457, (-(fp_c3.data[1].y)), (-(temp_458 * (-(fp_c3.data[2].y)))));
    temp_462 = temp_455 * cos((temp_452 - roundEven(temp_452)) * 6.28318548);
    temp_463 = exp2(fma(temp_400, 2.0, 1.0) * log2(abs(clamp(fma(fma(temp_317, temp_374, fma(temp_312, temp_365, temp_314 * temp_353)) * (1.0 / temp_381), 0.5, 0.5), 0.0, 1.0))));
    temp_464 = temp_455 * sin((temp_452 - roundEven(temp_452)) * 6.28318548);
    temp_465 = fma(fma(temp_457, temp_461, (-(temp_456 * temp_459))), temp_464, fma(temp_460, temp_462, temp_458));
    temp_466 = fma(fma(temp_458, temp_459, (-(temp_457 * temp_460))), temp_464, fma(temp_461, temp_462, temp_456));
    temp_467 = fma(fma(temp_456, temp_460, (-(temp_458 * temp_461))), temp_464, fma(temp_459, temp_462, temp_457));
    temp_468 = (-(temp_189)) + 1.0;
    temp_469 = temp_442 * 0.325735092;
    temp_470 = temp_394 * temp_463 * 2.0;
    temp_471 = exp2(fma(clamp(temp_390 * (1.0 / max(temp_383, 9.99999975E-06)), 0.0, 1.0), 2.0, 1.0) * log2(abs(clamp(fma(fma(temp_317, temp_376, fma(temp_312, temp_373, temp_314 * temp_362)) * (1.0 / temp_387), 0.5, 0.5), 0.0, 1.0))));
    temp_472 = temp_468 * fp_c5.data[50].y;
    temp_473 = temp_472 != 0.0;
    temp_474 = inversesqrt(fma(temp_467, temp_467, fma(temp_466, temp_466, temp_465 * temp_465)));
    temp_475 = temp_395 * exp2(fma(temp_401, 2.0, 1.0) * log2(abs(clamp(fma(fma(temp_317, temp_375, fma(temp_312, temp_370, temp_314 * temp_360)) * (1.0 / temp_384), 0.5, 0.5), 0.0, 1.0)))) * 2.0;
    temp_476 = 0.0 != fp_c6.data[64].w;
    temp_477 = temp_396 * temp_471 * 2.0;
    temp_478 = temp_463;
    temp_479 = temp_471;
    temp_480 = temp_443;
    temp_481 = floatBitsToInt(temp_446);
    if (!temp_473)
    {
        temp_478 = temp_192;
    }
    temp_482 = temp_478;
    temp_483 = fma(clamp(0.0 + temp_451, 0.0, 1.0), (-(temp_188)) + fma(temp_188, 0.300000012, 0.100000001), temp_188);
    temp_484 = temp_482;
    if (!temp_473)
    {
        temp_479 = temp_193;
    }
    temp_485 = temp_479;
    temp_486 = temp_466 * temp_474;
    temp_487 = temp_465 * temp_474;
    temp_488 = temp_467 * temp_474;
    temp_489 = temp_485;
    if (!temp_473)
    {
        temp_480 = temp_194;
    }
    temp_490 = temp_480;
    temp_491 = temp_490;
    if (!(!temp_473))
    {
        temp_492 = fma(temp_472, -0.800000012, 1.0);
        temp_493 = clamp(fma(max(temp_449, temp_450), 1.81818175, -0.818181753), 0.0, 1.0);
        temp_494 = fma(temp_472, fma(clamp(0.0 + temp_193, 0.0, 1.0), temp_492, (-(temp_193))), temp_193);
        temp_495 = fma(temp_472, fma(clamp(temp_192 * 1.20000005, 0.0, 1.0), temp_492, (-(temp_192))), temp_192);
        temp_496 = fma(temp_472, fma(clamp(temp_194 * 0.800000012, 0.0, 1.0), temp_492, (-(temp_194))), temp_194);
        temp_497 = fma(temp_496, 0.114399999, fma(temp_495, 0.298900008, temp_494 * 0.586600006));
        temp_498 = (-(clamp(temp_497 * 77.0238037, 0.0, 1.0))) + 1.0;
        temp_499 = fma(temp_498, (-(temp_495)) + min(temp_192, temp_495 + 0.0149999997), temp_495);
        temp_500 = fma(temp_498, (-(temp_494)) + min(temp_193, temp_494 + 0.0149999997), temp_494);
        temp_501 = fma(temp_498, (-(temp_496)) + min(temp_194, temp_496 + 0.0149999997), temp_496);
        temp_502 = clamp(fma(temp_497, 7.77405453, -6.77405453), 0.0, 1.0);
        temp_484 = fma(temp_493, (-(temp_192)) + fma(temp_502, (-(temp_499)) + max(temp_192, temp_499 + -0.100000001), temp_499), temp_192);
        temp_489 = fma(temp_493, (-(temp_193)) + fma(temp_502, (-(temp_500)) + max(temp_193, temp_500 + -0.100000001), temp_500), temp_193);
        temp_491 = fma(temp_493, (-(temp_194)) + fma(temp_502, (-(temp_501)) + max(temp_194, temp_501 + -0.100000001), temp_501), temp_194);
    }
    temp_503 = temp_484;
    temp_504 = temp_489;
    temp_505 = temp_491;
    temp_506 = temp_21 * fp_c3.data[39].y;
    temp_507 = fma(temp_18, temp_18, fma(temp_19, temp_19, temp_21 * temp_21));
    temp_508 = fma(temp_18, fp_c3.data[36].z, fma(temp_19, fp_c3.data[36].x, temp_21 * fp_c3.data[36].y));
    temp_509 = fma(temp_18, fp_c3.data[37].z, fma(temp_19, fp_c3.data[37].x, temp_21 * fp_c3.data[37].y));
    temp_510 = fma(temp_18, fp_c3.data[38].z, fma(temp_19, fp_c3.data[38].x, temp_21 * fp_c3.data[38].y));
    temp_511 = fma(temp_18, fp_c3.data[39].z, fma(temp_19, fp_c3.data[39].x, temp_506));
    temp_512 = fma(temp_18, fp_c3.data[40].z, fma(temp_19, fp_c3.data[40].x, temp_21 * fp_c3.data[40].y));
    temp_513 = floatBitsToInt(temp_508);
    temp_514 = floatBitsToInt(temp_509);
    temp_515 = floatBitsToInt(temp_506);
    temp_516 = floatBitsToInt(temp_510);
    temp_517 = floatBitsToInt(temp_511);
    temp_518 = floatBitsToInt(temp_512);
    temp_519 = floatBitsToInt(temp_511);
    temp_520 = floatBitsToInt(temp_511);
    if (!temp_476)
    {
        temp_245 = 0.0;
    }
    temp_521 = temp_245;
    temp_522 = temp_521;
    if (!temp_476)
    {
        temp_246 = 1.0;
    }
    temp_523 = temp_246;
    temp_524 = temp_21 * inversesqrt(temp_507);
    temp_525 = temp_19 * inversesqrt(temp_507);
    temp_526 = temp_18 * inversesqrt(temp_507);
    temp_527 = fma(temp_526, fp_c3.data[11].z, fma(temp_525, fp_c3.data[11].x, temp_524 * fp_c3.data[11].y));
    temp_528 = fma(temp_526, fp_c3.data[12].z, fma(temp_525, fp_c3.data[12].x, temp_524 * fp_c3.data[12].y));
    temp_529 = fma(temp_526, fp_c3.data[13].z, fma(temp_525, fp_c3.data[13].x, temp_524 * fp_c3.data[13].y));
    temp_530 = temp_523;
    temp_531 = undef;
    if (!(!temp_476))
    {
        temp_532 = (min(max(0, int(trunc(log2(max(temp_18 * fp_c3.data[151].x, 1.0)) * 0.693147182 * fp_c3.data[150].w))), -2 + floatBitsToInt(fp_c3.data[149].z) + 1) * floatBitsToInt(fp_c3.data[148].y) + min(max(0, int(trunc(temp_3 * float(floatBitsToInt(fp_c3.data[148].x))))), -2 + floatBitsToInt(fp_c3.data[148].x) + 1) * floatBitsToInt(fp_c3.data[149].y) + min(max(0, int(trunc(temp_2 * float(floatBitsToInt(fp_c3.data[149].y))))), -2 + floatBitsToInt(fp_c3.data[149].y) + 1)) * floatBitsToInt(fp_c3.data[148].w) + floatBitsToInt(fp_c3.data[148].z) << 2;
        temp_532 = floatBitsToInt(readInvocationARB(intBitsToFloat(temp_532), gl_SubGroupInvocationARB & 0xFFFFFFFCu));
        temp_533 = uintBitsToFloat(fp_s2.data[int(uint(temp_532 + 8) >> 2)]);
        temp_534 = floatBitsToInt(temp_533) > 0;
        temp_535 = fp_c3.data[148].w;
        temp_536 = intBitsToFloat(temp_532);
        if (!temp_534)
        {
            temp_535 = 1.0;
            temp_536 = 0.0;
        }
        temp_537 = temp_535;
        temp_538 = temp_536;
        temp_539 = temp_538;
        temp_540 = temp_537;
        temp_541 = undef;
        if (!(!temp_534))
        {
            temp_542 = 0;
            temp_543 = undef;
            temp_544 = undef;
            temp_545 = 0.0;
            temp_546 = undef;
            temp_547 = undef;
            temp_548 = 0.0;
            temp_549 = 0.0;
            temp_550 = 1.0;
            do
            {
                temp_551 = temp_542;
                temp_552 = temp_513;
                temp_553 = temp_514;
                temp_554 = temp_515;
                temp_555 = temp_516;
                temp_556 = temp_517;
                temp_557 = floatBitsToInt(temp_265);
                temp_558 = temp_518;
                temp_559 = temp_145;
                temp_560 = temp_481;
                temp_561 = temp_266;
                temp_562 = temp_119;
                temp_563 = temp_543;
                temp_564 = temp_544;
                temp_565 = temp_545;
                temp_566 = temp_546;
                temp_567 = temp_547;
                temp_568 = temp_548;
                temp_569 = floatBitsToInt(temp_549);
                temp_570 = temp_550;
                temp_571 = uintBitsToFloat(fp_s2.data[int(uint(int(fp_s2.data[int(uint(temp_532 + 12) >> 2)]) + floatBitsToInt(fp_c3.data[149].x) + temp_551 << 2) >> 2)]);
                temp_572 = floatBitsToInt(temp_571) * 96;
                temp_573 = temp_572 + 96;
                temp_574 = uintBitsToFloat(fp_s3.data[int(uint(temp_573) >> 2)]);
                temp_575 = uintBitsToFloat(fp_s3.data[int(uint(temp_573 + 8) >> 2)]);
                temp_576 = uintBitsToFloat(fp_s3.data[int(uint(temp_573 + 12) >> 2)]);
                temp_577 = temp_551 + 1;
                temp_578 = temp_572 + 80;
                temp_542 = temp_577;
                temp_579 = temp_559;
                temp_580 = temp_562;
                temp_581 = temp_563;
                temp_582 = temp_564;
                temp_583 = temp_565;
                temp_584 = temp_566;
                temp_585 = temp_567;
                temp_586 = temp_560;
                temp_587 = temp_561;
                temp_588 = temp_562;
                temp_589 = temp_563;
                temp_590 = temp_564;
                temp_591 = temp_565;
                temp_592 = temp_566;
                temp_593 = temp_567;
                temp_594 = temp_568;
                temp_595 = intBitsToFloat(temp_569);
                temp_596 = temp_570;
                temp_597 = temp_552;
                temp_598 = temp_553;
                temp_599 = temp_554;
                temp_600 = temp_555;
                temp_601 = temp_556;
                temp_602 = temp_557;
                temp_603 = temp_558;
                temp_604 = temp_559;
                temp_605 = temp_560;
                temp_606 = temp_561;
                temp_607 = temp_562;
                temp_608 = temp_563;
                temp_609 = temp_564;
                temp_610 = temp_565;
                temp_611 = temp_566;
                temp_612 = temp_567;
                temp_613 = temp_568;
                temp_614 = temp_569;
                temp_615 = temp_570;
                if (!(int(fp_s3.data[int(uint(temp_572 + 16) >> 2)]) != 202 || !((floatBitsToInt(temp_574) | int(fp_s3.data[int(uint(temp_573 + 4) >> 2)])) != 0)))
                {
                    temp_616 = floatBitsToInt(temp_571) * 96 + 32;
                    temp_617 = temp_616 + 32;
                    temp_618 = uintBitsToFloat(fp_s3.data[int(uint(temp_617 + 12) >> 2)]);
                    temp_619 = temp_616 + 16;
                    temp_620 = uintBitsToFloat(fp_s3.data[int(uint(temp_616 + 4) >> 2)]);
                    temp_621 = uintBitsToFloat(fp_s3.data[int(uint(temp_616 + 8) >> 2)]);
                    temp_622 = uintBitsToFloat(fp_s3.data[int(uint(temp_616 + 12) >> 2)]);
                    temp_623 = temp_618 + fma(temp_389, uintBitsToFloat(fp_s3.data[int(uint(temp_617 + 8) >> 2)]), fma(temp_398, uintBitsToFloat(fp_s3.data[int(uint(temp_617) >> 2)]), temp_386 * uintBitsToFloat(fp_s3.data[int(uint(temp_617 + 4) >> 2)])));
                    temp_624 = fma(temp_398, uintBitsToFloat(fp_s3.data[int(uint(temp_619) >> 2)]), temp_386 * uintBitsToFloat(fp_s3.data[int(uint(temp_619 + 4) >> 2)]));
                    temp_625 = uintBitsToFloat(fp_s3.data[int(uint(temp_619 + 12) >> 2)]) + fma(temp_389, uintBitsToFloat(fp_s3.data[int(uint(temp_619 + 8) >> 2)]), temp_624);
                    temp_626 = temp_622 + fma(temp_389, temp_621, fma(temp_398, uintBitsToFloat(fp_s3.data[int(uint(temp_616) >> 2)]), temp_386 * temp_620));
                    temp_627 = floatBitsToInt(temp_620);
                    temp_628 = floatBitsToInt(temp_621);
                    temp_629 = floatBitsToInt(temp_622);
                    temp_630 = floatBitsToInt(temp_626);
                    temp_631 = floatBitsToInt(temp_625);
                    temp_632 = floatBitsToInt(temp_624);
                    temp_633 = floatBitsToInt(temp_626);
                    temp_634 = floatBitsToInt(temp_625);
                    temp_597 = floatBitsToInt(temp_618);
                    temp_598 = floatBitsToInt(temp_620);
                    temp_599 = floatBitsToInt(temp_621);
                    temp_600 = floatBitsToInt(temp_622);
                    temp_601 = floatBitsToInt(temp_624);
                    temp_602 = floatBitsToInt(temp_626);
                    temp_603 = floatBitsToInt(temp_625);
                    if (!(temp_623 >= 1.0))
                    {
                        temp_635 = uintBitsToFloat(fp_s3.data[int(uint(temp_578) >> 2)]);
                        temp_636 = uintBitsToFloat(fp_s3.data[int(uint(temp_578 + 4) >> 2)]);
                        temp_637 = uintBitsToFloat(fp_s3.data[int(uint(temp_578 + 8) >> 2)]);
                        temp_638 = uintBitsToFloat(fp_s3.data[int(uint(temp_578 + 12) >> 2)]);
                        temp_639 = float(bitfieldExtract(floatBitsToUint(temp_635) >> 2, 0, 2));
                        temp_640 = temp_639 != 1.0;
                        temp_641 = temp_640;
                        temp_642 = floatBitsToInt(temp_638);
                        if (!temp_640)
                        {
                            temp_579 = false;
                        }
                        temp_643 = temp_579;
                        temp_644 = temp_643;
                        if (!(!temp_640))
                        {
                            temp_645 = fma(abs(fma(temp_2, 2.0, -1.0) * fp_c3.data[15].z) * 0.714285731 * (abs(fma(temp_2, 2.0, -1.0) * fp_c3.data[15].z) * 0.714285731), -0.899999976, 0.899999976);
                            temp_646 = (temp_639 + -1.0) * ((-(abs(fma(temp_3, 2.0, -1.0) * fp_c6.data[40].y))) + temp_645);
                            temp_627 = floatBitsToInt(temp_646);
                            temp_628 = floatBitsToInt(temp_645);
                            temp_629 = 0x3F666666;
                            temp_644 = temp_646 < 0.0;
                        }
                        temp_647 = temp_627;
                        temp_648 = temp_628;
                        temp_649 = temp_629;
                        temp_650 = temp_644;
                        temp_651 = temp_647;
                        temp_652 = temp_648;
                        temp_653 = temp_649;
                        temp_654 = temp_650;
                        if (temp_650)
                        {
                            temp_641 = false;
                        }
                        temp_655 = temp_641;
                        temp_656 = bitfieldExtract(floatBitsToUint(temp_575), 0, 4);
                        temp_657 = float(bitfieldExtract(floatBitsToUint(temp_575) >> 4, 0, 12));
                        temp_658 = bitfieldExtract(floatBitsToUint(temp_635), 0, 2);
                        temp_659 = float(bitfieldExtract(floatBitsToUint(temp_635) >> 4, 0, 12));
                        temp_660 = temp_655;
                        temp_661 = temp_655;
                        if (!temp_650)
                        {
                            temp_662 = float(bitfieldExtract(floatBitsToUint(temp_637), 8, 8));
                            temp_663 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_638)).y;
                            temp_664 = int(temp_656) != 2;
                            temp_665 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_636)).x;
                            temp_666 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_638)).x + fp_c3.data[12].w;
                            temp_667 = temp_663 + temp_666;
                            temp_668 = (-(temp_665)) + (-0.0 + unpackHalf2x16(floatBitsToUint(temp_636)).y);
                            temp_669 = sqrt(temp_507) + (-(temp_665));
                            temp_670 = float(bitfieldExtract(floatBitsToUint(temp_637), 16, 8));
                            temp_671 = ((-(temp_670)) + float(bitfieldExtract(floatBitsToUint(temp_637), 24, 8))) * 0.00392156886;
                            temp_672 = clamp(fma(temp_662, -0.00392156886, (-(temp_623)) + 1.0) * (1.0 / (((-(temp_662)) + float(bitfieldExtract(floatBitsToUint(temp_637), 0, 8))) * 0.00392156886)), 0.0, 1.0) * 0.00392156886;
                            temp_673 = 1.0 / temp_671;
                            temp_674 = (-(clamp(temp_669 * (1.0 / temp_668), 0.0, 1.0))) + 1.0;
                            temp_675 = (-(clamp(fma(temp_670, -0.00392156886, (-(clamp((temp_20 + (-(temp_667))) * (1.0 / ((-(temp_667)) + ((-(temp_663)) + temp_666))), 0.0, 1.0))) + 1.0) * temp_673, 0.0, 1.0))) + 1.0;
                            temp_676 = clamp(temp_675 * (temp_674 * (float(bitfieldExtract(floatBitsToUint(temp_635), 24, 8)) * temp_672)), 0.0, 1.0);
                            temp_677 = clamp(temp_674 * (float(bitfieldExtract(floatBitsToUint(temp_635), 16, 8)) * temp_672), 0.0, 1.0);
                            temp_678 = temp_676;
                            temp_679 = temp_673;
                            temp_680 = floatBitsToInt(temp_674);
                            temp_681 = floatBitsToInt(temp_662);
                            temp_682 = floatBitsToInt(temp_669);
                            temp_683 = floatBitsToInt(temp_675);
                            temp_684 = floatBitsToInt(temp_668);
                            temp_685 = floatBitsToInt(temp_671);
                            temp_686 = temp_664;
                            temp_687 = temp_664;
                            temp_642 = floatBitsToInt(temp_674);
                            temp_651 = floatBitsToInt(temp_662);
                            temp_652 = floatBitsToInt(temp_669);
                            temp_653 = floatBitsToInt(temp_675);
                            temp_632 = floatBitsToInt(temp_668);
                            temp_654 = temp_664;
                            temp_586 = floatBitsToInt(temp_671);
                            temp_587 = floatBitsToInt(temp_677);
                            if (!temp_664)
                            {
                                temp_678 = temp_676 * ((-(clamp(sqrt(fma(temp_67 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_576)).y + fp_c3.data[13].w)), temp_67 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_576)).y + fp_c3.data[13].w)), fma(temp_65 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_575)).y + fp_c3.data[11].w)), temp_65 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_575)).y + fp_c3.data[11].w)), (temp_20 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_576)).x + fp_c3.data[12].w))) * (temp_20 + (-(-0.0 + unpackHalf2x16(floatBitsToUint(temp_576)).x + fp_c3.data[12].w)))))) * 3.33333325, 0.0, 1.0))) + 1.0);
                            }
                            temp_688 = temp_678;
                            temp_689 = temp_677 != (-(temp_688));
                            if (!temp_689)
                            {
                                temp_660 = false;
                            }
                            temp_690 = temp_660;
                            temp_661 = temp_690;
                            if (!(!temp_689))
                            {
                                temp_691 = int(temp_658) != 0;
                                if (!temp_691)
                                {
                                    temp_692 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_626, temp_625, temp_623), 0.0);
                                    temp_693 = temp_692;
                                }
                                else
                                {
                                    temp_694 = uint(int(min(uint(int(temp_658) + -1), 3u)) << 2) >> 2;
                                    temp_695 = fp_c1.data[int(temp_694 >> 2)][int(temp_694) & 3];
                                    if (!(floatBitsToInt(temp_695) == 0x3D70))
                                    {
                                        temp_696 = floatBitsToInt(temp_695) == 0x3EF0;
                                        if (!temp_696)
                                        {
                                            temp_697 = true;
                                        }
                                    }
                                    if (!temp_696)
                                    {
                                        if (!temp_697)
                                        {
                                            temp_698 = fma(temp_659, 3.05250323E-05, temp_625);
                                            temp_699 = fma(temp_659, 3.05250323E-05, temp_626);
                                            temp_700 = fma(temp_659, -3.05250323E-05, temp_626);
                                            temp_701 = fma(temp_659, -3.05250323E-05, temp_625);
                                            temp_702 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_699, temp_698, temp_623), 0.0);
                                            temp_703 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_700, temp_698, temp_623), 0.0);
                                            temp_704 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_699, temp_701, temp_623), 0.0);
                                            temp_705 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_700, temp_701, temp_623), 0.0);
                                            temp_680 = floatBitsToInt(temp_704);
                                            temp_681 = floatBitsToInt(temp_705);
                                            temp_682 = floatBitsToInt(temp_574);
                                            temp_683 = floatBitsToInt(temp_623);
                                            temp_684 = floatBitsToInt(temp_623);
                                            temp_583 = temp_574;
                                            temp_693 = (temp_702 + temp_703 + temp_704 + temp_705) * 0.25;
                                        }
                                    }
                                    if (false || temp_697 || temp_696)
                                    {
                                        if (!temp_697 || temp_696)
                                        {
                                            temp_696 = false;
                                            temp_706 = fma(temp_659, 6.10500647E-05, temp_625);
                                            temp_707 = fma(temp_659, 6.10500647E-05, temp_626);
                                            temp_708 = fma(temp_659, -6.10500647E-05, temp_626);
                                            temp_709 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_626, temp_706, temp_623), 0.0);
                                            temp_710 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_707, temp_706, temp_623), 0.0);
                                            temp_711 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_708, temp_706, temp_623), 0.0);
                                            temp_712 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_707, temp_625, temp_623), 0.0);
                                            temp_713 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_626, temp_625, temp_623), 0.0);
                                            temp_714 = fma(temp_659, -6.10500647E-05, temp_625);
                                            temp_715 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_708, temp_625, temp_623), 0.0);
                                            temp_716 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_707, temp_714, temp_623), 0.0);
                                            temp_717 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_626, temp_714, temp_623), 0.0);
                                            temp_718 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_708, temp_714, temp_623), 0.0);
                                            temp_719 = temp_710 + temp_709 + temp_711 + temp_712;
                                            temp_680 = floatBitsToInt(temp_717);
                                            temp_681 = floatBitsToInt(temp_623);
                                            temp_682 = floatBitsToInt(temp_574);
                                            temp_683 = floatBitsToInt(temp_623);
                                            temp_684 = floatBitsToInt(temp_718);
                                            temp_685 = floatBitsToInt(temp_623);
                                            temp_580 = floatBitsToInt(temp_710);
                                            temp_581 = floatBitsToInt(temp_719);
                                            temp_582 = floatBitsToInt(temp_712);
                                            temp_583 = temp_574;
                                            temp_693 = (temp_713 + temp_719 + temp_715 + temp_716 + temp_717 + temp_718) * 0.111111112;
                                        }
                                        if (false || temp_697)
                                        {
                                            temp_697 = false;
                                            temp_720 = int(temp_658) != 3;
                                            if (temp_720)
                                            {
                                                temp_679 = 0.0;
                                            }
                                            temp_721 = temp_679;
                                            temp_693 = temp_721;
                                            if (!temp_720)
                                            {
                                                temp_722 = fma(temp_659, 9.15751007E-05, temp_625);
                                                temp_723 = fma(temp_659, 9.15751007E-05, temp_626);
                                                temp_724 = fma(temp_659, 3.05250323E-05, temp_626);
                                                temp_725 = fma(temp_659, -3.05250323E-05, temp_626);
                                                temp_726 = fma(temp_659, -9.15751007E-05, temp_626);
                                                temp_727 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_723, temp_722, temp_623), 0.0);
                                                temp_728 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_724, temp_722, temp_623), 0.0);
                                                temp_729 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_725, temp_722, temp_623), 0.0);
                                                temp_730 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_726, temp_722, temp_623), 0.0);
                                                temp_731 = fma(temp_659, 3.05250323E-05, temp_625);
                                                temp_732 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_723, temp_731, temp_623), 0.0);
                                                temp_733 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_724, temp_731, temp_623), 0.0);
                                                temp_734 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_725, temp_731, temp_623), 0.0);
                                                temp_735 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_726, temp_731, temp_623), 0.0);
                                                temp_736 = fma(temp_659, -3.05250323E-05, temp_625);
                                                temp_737 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_723, temp_736, temp_623), 0.0);
                                                temp_738 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_724, temp_736, temp_623), 0.0);
                                                temp_739 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_725, temp_736, temp_623), 0.0);
                                                temp_740 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_726, temp_736, temp_623), 0.0);
                                                temp_741 = temp_734 + (temp_733 + (temp_727 + temp_728 + temp_729 + temp_730 + temp_732)) + temp_735 + temp_737;
                                                temp_742 = fma(temp_659, -9.15751007E-05, temp_625);
                                                temp_743 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_723, temp_742, temp_623), 0.0);
                                                temp_744 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_724, temp_742, temp_623), 0.0);
                                                temp_745 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_725, temp_742, temp_623), 0.0);
                                                temp_746 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_726, temp_742, temp_623), 0.0);
                                                temp_747 = temp_739 + (temp_738 + temp_741) + temp_740 + temp_743 + temp_744 + temp_745 + temp_746;
                                                temp_680 = floatBitsToInt(temp_744);
                                                temp_681 = floatBitsToInt(temp_745);
                                                temp_682 = floatBitsToInt(temp_723);
                                                temp_683 = floatBitsToInt(temp_743);
                                                temp_684 = floatBitsToInt(temp_623);
                                                temp_685 = floatBitsToInt(temp_623);
                                                temp_580 = floatBitsToInt(temp_747);
                                                temp_581 = floatBitsToInt(temp_739);
                                                temp_582 = floatBitsToInt(temp_741);
                                                temp_583 = temp_574;
                                                temp_693 = temp_747 * 0.0625;
                                            }
                                        }
                                    }
                                }
                                temp_748 = temp_680;
                                temp_749 = temp_681;
                                temp_750 = temp_682;
                                temp_751 = temp_683;
                                temp_752 = temp_684;
                                temp_753 = temp_685;
                                temp_754 = temp_580;
                                temp_755 = temp_581;
                                temp_756 = temp_582;
                                temp_757 = temp_583;
                                temp_758 = temp_693;
                                temp_759 = temp_757;
                                temp_760 = temp_748;
                                temp_761 = temp_749;
                                temp_762 = temp_750;
                                temp_763 = temp_751;
                                temp_764 = temp_752;
                                temp_765 = temp_753;
                                temp_766 = temp_754;
                                temp_767 = temp_755;
                                temp_768 = temp_756;
                                if (!(!(int(temp_656) >= 2)))
                                {
                                    temp_769 = temp_664;
                                    if (!temp_769)
                                    {
                                        temp_770 = fma(temp_657, 6.10500647E-05, temp_625);
                                        temp_771 = fma(temp_657, 6.10500647E-05, temp_626);
                                        temp_772 = fma(temp_657, -6.10500647E-05, temp_626);
                                        temp_773 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_771, temp_770, temp_623), 0.0);
                                        temp_774 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_626, temp_770, temp_623), 0.0);
                                        temp_775 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_772, temp_770, temp_623), 0.0);
                                        temp_776 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_771, temp_625, temp_623), 0.0);
                                        temp_777 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_626, temp_625, temp_623), 0.0);
                                        temp_778 = fma(temp_657, -6.10500647E-05, temp_625);
                                        temp_779 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_772, temp_625, temp_623), 0.0);
                                        temp_780 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_771, temp_778, temp_623), 0.0);
                                        temp_781 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_626, temp_778, temp_623), 0.0);
                                        temp_782 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_772, temp_778, temp_623), 0.0);
                                        temp_760 = floatBitsToInt(temp_782);
                                        temp_761 = floatBitsToInt(temp_623);
                                        temp_762 = floatBitsToInt(temp_574);
                                        temp_763 = floatBitsToInt(temp_781);
                                        temp_764 = floatBitsToInt(temp_778);
                                        temp_631 = floatBitsToInt(temp_778);
                                        temp_765 = floatBitsToInt(temp_623);
                                        temp_783 = (temp_777 + (temp_773 + temp_774 + temp_775 + temp_776) + temp_779 + temp_780 + temp_781 + temp_782) * 0.111111112;
                                        temp_784 = true;
                                    }
                                }
                                if (!temp_784 || temp_769)
                                {
                                    if (!temp_769)
                                    {
                                        temp_785 = int(temp_656) != 1;
                                        temp_686 = temp_785;
                                        temp_687 = temp_785;
                                    }
                                    if (!temp_785 && !temp_769)
                                    {
                                        if (!temp_691)
                                        {
                                            temp_786 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_626, temp_625, temp_623), 0.0);
                                            temp_783 = temp_786;
                                            temp_784 = true;
                                        }
                                        else
                                        {
                                            temp_787 = uint((int(min(uint(int(temp_658) + -1), 3u)) << 2) + 16) >> 2;
                                            temp_788 = fp_c1.data[int(temp_787 >> 2)][int(temp_787) & 3];
                                            if (!(floatBitsToInt(temp_788) == 0x4A80))
                                            {
                                                temp_789 = floatBitsToInt(temp_788) == 0x4C00;
                                                if (!temp_789)
                                                {
                                                    temp_790 = true;
                                                }
                                            }
                                            if (!temp_789)
                                            {
                                                if (!temp_790)
                                                {
                                                    temp_791 = fma(temp_657, 3.05250323E-05, temp_625);
                                                    temp_792 = fma(temp_657, 3.05250323E-05, temp_626);
                                                    temp_793 = fma(temp_657, -3.05250323E-05, temp_625);
                                                    temp_794 = fma(temp_657, -3.05250323E-05, temp_626);
                                                    temp_795 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_792, temp_791, temp_623), 0.0);
                                                    temp_796 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_794, temp_791, temp_623), 0.0);
                                                    temp_797 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_792, temp_793, temp_623), 0.0);
                                                    temp_798 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_794, temp_793, temp_623), 0.0);
                                                    temp_760 = floatBitsToInt(temp_796);
                                                    temp_761 = floatBitsToInt(temp_797);
                                                    temp_762 = floatBitsToInt(temp_574);
                                                    temp_763 = floatBitsToInt(temp_798);
                                                    temp_764 = floatBitsToInt(temp_793);
                                                    temp_630 = floatBitsToInt(temp_794);
                                                    temp_631 = floatBitsToInt(temp_791);
                                                    temp_783 = (temp_795 + temp_796 + temp_797 + temp_798) * 0.25;
                                                    temp_784 = true;
                                                }
                                            }
                                            if (!temp_784 || temp_790 || temp_789)
                                            {
                                                if (!temp_790 || temp_789)
                                                {
                                                    temp_789 = false;
                                                    temp_799 = fma(temp_657, 6.10500647E-05, temp_625);
                                                    temp_800 = fma(temp_657, 6.10500647E-05, temp_626);
                                                    temp_801 = fma(temp_657, -6.10500647E-05, temp_626);
                                                    temp_802 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_800, temp_799, temp_623), 0.0);
                                                    temp_803 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_626, temp_799, temp_623), 0.0);
                                                    temp_804 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_801, temp_799, temp_623), 0.0);
                                                    temp_805 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_800, temp_625, temp_623), 0.0);
                                                    temp_806 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_626, temp_625, temp_623), 0.0);
                                                    temp_807 = fma(temp_657, -6.10500647E-05, temp_625);
                                                    temp_808 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_801, temp_625, temp_623), 0.0);
                                                    temp_809 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_800, temp_807, temp_623), 0.0);
                                                    temp_810 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_626, temp_807, temp_623), 0.0);
                                                    temp_811 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_801, temp_807, temp_623), 0.0);
                                                    temp_760 = floatBitsToInt(temp_811);
                                                    temp_761 = floatBitsToInt(temp_623);
                                                    temp_762 = floatBitsToInt(temp_574);
                                                    temp_763 = floatBitsToInt(temp_810);
                                                    temp_764 = floatBitsToInt(temp_807);
                                                    temp_631 = floatBitsToInt(temp_807);
                                                    temp_765 = floatBitsToInt(temp_623);
                                                    temp_783 = (temp_806 + (temp_802 + temp_803 + temp_804 + temp_805) + temp_808 + temp_809 + temp_810 + temp_811) * 0.111111112;
                                                    temp_784 = true;
                                                }
                                                if (!temp_784 || temp_790)
                                                {
                                                    temp_790 = false;
                                                    temp_812 = int(temp_658) != 3;
                                                    if (temp_812)
                                                    {
                                                        temp_759 = 0.0;
                                                    }
                                                    temp_813 = temp_759;
                                                    temp_783 = temp_813;
                                                    temp_784 = temp_812;
                                                    if (!temp_784)
                                                    {
                                                        temp_814 = fma(temp_657, 9.15751007E-05, temp_625);
                                                        temp_815 = fma(temp_657, 9.15751007E-05, temp_626);
                                                        temp_816 = fma(temp_657, 3.05250323E-05, temp_626);
                                                        temp_817 = fma(temp_657, -3.05250323E-05, temp_626);
                                                        temp_818 = fma(temp_657, -9.15751007E-05, temp_626);
                                                        temp_819 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_815, temp_814, temp_623), 0.0);
                                                        temp_820 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_816, temp_814, temp_623), 0.0);
                                                        temp_821 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_817, temp_814, temp_623), 0.0);
                                                        temp_822 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_818, temp_814, temp_623), 0.0);
                                                        temp_823 = fma(temp_657, 3.05250323E-05, temp_625);
                                                        temp_824 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_815, temp_823, temp_623), 0.0);
                                                        temp_825 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_816, temp_823, temp_623), 0.0);
                                                        temp_826 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_817, temp_823, temp_623), 0.0);
                                                        temp_827 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_818, temp_823, temp_623), 0.0);
                                                        temp_828 = temp_819 + temp_820 + temp_821;
                                                        temp_829 = fma(temp_657, -3.05250323E-05, temp_625);
                                                        temp_830 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_816, temp_829, temp_623), 0.0);
                                                        temp_831 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_815, temp_829, temp_623), 0.0);
                                                        temp_832 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_817, temp_829, temp_623), 0.0);
                                                        temp_833 = fma(temp_657, -9.15751007E-05, temp_625);
                                                        temp_834 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_818, temp_829, temp_623), 0.0);
                                                        temp_835 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_815, temp_833, temp_623), 0.0);
                                                        temp_836 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_816, temp_833, temp_623), 0.0);
                                                        temp_837 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_817, temp_833, temp_623), 0.0);
                                                        temp_838 = textureLod(sampler2DShadow(uvec2(uint(int(min(uint(floatBitsToInt(temp_574) & 0xFFFFF), 0xFFFFFu))) | (uint(int(min(floatBitsToUint(temp_574) >> 20, 0xFFFu))) << 20), 0u)), vec3(temp_818, temp_833, temp_623), 0.0);
                                                        temp_839 = temp_830 + (temp_826 + (temp_825 + (temp_828 + temp_822 + temp_824)) + temp_827 + temp_831);
                                                        temp_840 = temp_832 + temp_839 + temp_834;
                                                        temp_841 = temp_840 + temp_835;
                                                        temp_760 = floatBitsToInt(temp_833);
                                                        temp_761 = floatBitsToInt(temp_833);
                                                        temp_762 = floatBitsToInt(temp_841);
                                                        temp_763 = floatBitsToInt(temp_623);
                                                        temp_764 = floatBitsToInt(temp_623);
                                                        temp_630 = floatBitsToInt(temp_574);
                                                        temp_631 = floatBitsToInt(temp_623);
                                                        temp_765 = floatBitsToInt(temp_833);
                                                        temp_766 = floatBitsToInt(temp_826);
                                                        temp_767 = floatBitsToInt(temp_828);
                                                        temp_768 = floatBitsToInt(temp_827);
                                                        temp_584 = floatBitsToInt(temp_839);
                                                        temp_585 = floatBitsToInt(temp_840);
                                                        temp_783 = (temp_841 + temp_836 + temp_837 + temp_838) * 0.0625;
                                                        temp_784 = true;
                                                    }
                                                }
                                            }
                                        }
                                    }
                                    else
                                    {
                                        temp_769 = false;
                                        temp_842 = temp_686;
                                        temp_687 = temp_842;
                                        temp_783 = temp_758;
                                    }
                                }
                                temp_784 = false;
                                temp_843 = temp_760;
                                temp_844 = temp_761;
                                temp_845 = temp_762;
                                temp_846 = temp_763;
                                temp_847 = temp_764;
                                temp_848 = temp_630;
                                temp_849 = temp_631;
                                temp_850 = temp_687;
                                temp_851 = temp_765;
                                temp_852 = temp_766;
                                temp_853 = temp_767;
                                temp_854 = temp_768;
                                temp_855 = temp_584;
                                temp_856 = temp_585;
                                temp_857 = temp_783;
                                temp_642 = temp_843;
                                temp_651 = temp_844;
                                temp_652 = temp_845;
                                temp_653 = temp_846;
                                temp_632 = temp_847;
                                temp_633 = temp_848;
                                temp_634 = temp_849;
                                temp_654 = temp_850;
                                temp_586 = temp_851;
                                temp_588 = temp_852;
                                temp_589 = temp_853;
                                temp_590 = temp_854;
                                temp_591 = temp_677 * ((-(temp_758)) + 1.0);
                                temp_592 = temp_855;
                                temp_593 = temp_856;
                                temp_594 = ((-(temp_857)) + 1.0) * temp_688;
                                temp_661 = true;
                            }
                        }
                        temp_858 = temp_642;
                        temp_859 = temp_651;
                        temp_860 = temp_652;
                        temp_861 = temp_653;
                        temp_862 = temp_632;
                        temp_863 = temp_633;
                        temp_864 = temp_634;
                        temp_865 = temp_654;
                        temp_866 = temp_586;
                        temp_867 = temp_587;
                        temp_868 = temp_588;
                        temp_869 = temp_589;
                        temp_870 = temp_590;
                        temp_871 = temp_591;
                        temp_872 = temp_592;
                        temp_873 = temp_593;
                        temp_874 = temp_594;
                        temp_875 = temp_661;
                        temp_597 = temp_858;
                        temp_598 = temp_859;
                        temp_599 = temp_860;
                        temp_600 = temp_861;
                        temp_601 = temp_862;
                        temp_602 = temp_863;
                        temp_603 = temp_864;
                        temp_604 = temp_865;
                        temp_605 = temp_866;
                        temp_606 = temp_867;
                        temp_607 = temp_868;
                        temp_608 = temp_869;
                        temp_609 = temp_870;
                        temp_610 = temp_871;
                        temp_611 = temp_872;
                        temp_612 = temp_873;
                        temp_613 = temp_874;
                        if (temp_875)
                        {
                            temp_595 = max(intBitsToFloat(temp_569), temp_871);
                            temp_596 = min((-(temp_874)) + 1.0, temp_570);
                        }
                        temp_876 = floatBitsToInt(temp_595);
                        temp_877 = temp_596;
                        temp_614 = temp_876;
                        temp_615 = temp_877;
                    }
                }
                temp_878 = temp_597;
                temp_879 = temp_598;
                temp_880 = temp_599;
                temp_881 = temp_600;
                temp_882 = temp_601;
                temp_883 = temp_602;
                temp_884 = temp_603;
                temp_885 = temp_604;
                temp_886 = temp_605;
                temp_887 = temp_606;
                temp_888 = temp_607;
                temp_889 = temp_608;
                temp_890 = temp_609;
                temp_891 = temp_610;
                temp_892 = temp_611;
                temp_893 = temp_612;
                temp_894 = temp_613;
                temp_895 = temp_614;
                temp_896 = temp_615;
                temp_513 = temp_878;
                temp_514 = temp_879;
                temp_515 = temp_880;
                temp_516 = temp_881;
                temp_517 = temp_882;
                temp_265 = intBitsToFloat(temp_883);
                temp_518 = temp_884;
                temp_145 = temp_885;
                temp_481 = temp_886;
                temp_266 = temp_887;
                temp_119 = temp_888;
                temp_543 = temp_889;
                temp_544 = temp_890;
                temp_545 = temp_891;
                temp_546 = temp_892;
                temp_547 = temp_893;
                temp_548 = temp_894;
                temp_549 = intBitsToFloat(temp_895);
                temp_550 = temp_896;
                temp_267 = intBitsToFloat(temp_883);
                temp_541 = temp_889;
                temp_519 = temp_882;
                if (temp_577 >= floatBitsToInt(temp_533))
                {
                    temp_897 = true;
                    if (temp_897)
                    {
                        break;
                    }
                }
            }
            while (true);
            temp_897 = false;
            temp_539 = intBitsToFloat(temp_895);
            temp_540 = temp_896;
        }
        temp_898 = temp_539;
        temp_899 = temp_540;
        temp_900 = temp_267;
        temp_901 = temp_541;
        temp_902 = temp_519;
        temp_522 = temp_898;
        temp_530 = temp_899;
        temp_268 = temp_900;
        temp_531 = temp_901;
        temp_520 = temp_902;
    }
    temp_903 = temp_522;
    temp_904 = temp_530;
    temp_905 = temp_268;
    temp_906 = temp_531;
    temp_907 = temp_520;
    temp_908 = 1.0 / (temp_512 + fp_c3.data[40].w);
    temp_909 = 1.0 / (temp_509 + fp_c3.data[37].w);
    temp_910 = texture(fp_t_tcb_32, vec2((temp_510 + fp_c3.data[38].w) * temp_908, (temp_511 + fp_c3.data[39].w) * temp_908)).x;
    temp_911 = texture(fp_t_tcb_30, vec2((fma(temp_18, fp_c3.data[35].z, fma(temp_19, fp_c3.data[35].x, temp_21 * fp_c3.data[35].y)) + fp_c3.data[35].w) * temp_909, (temp_508 + fp_c3.data[36].w) * temp_909)).x;
    temp_912 = (min(max(0, int(trunc(log2(max(temp_18 * fp_c3.data[151].x, 1.0)) * 0.693147182 * fp_c3.data[150].w))), floatBitsToInt(fp_c3.data[149].z) + -1) * floatBitsToInt(fp_c3.data[148].y) + min(max(0, int(trunc(temp_3 * float(floatBitsToInt(fp_c3.data[148].x))))), floatBitsToInt(fp_c3.data[148].x) + -1) * floatBitsToInt(fp_c3.data[149].y) + min(max(0, int(trunc(temp_2 * float(floatBitsToInt(fp_c3.data[149].y))))), floatBitsToInt(fp_c3.data[149].y) + -1)) * floatBitsToInt(fp_c3.data[148].w) + floatBitsToInt(fp_c3.data[148].z) << 2;
    temp_913 = fma(temp_189, temp_503 + -0.0399999991, 0.0399999991);
    temp_914 = temp_468 * temp_504;
    temp_915 = temp_483 * temp_483;
    temp_916 = max(0.0, clamp(fma(temp_67, fp_c3.data[0x319].z, fma(temp_65, fp_c3.data[0x319].x, temp_20 * fp_c3.data[0x319].y)) + fp_c3.data[0x319].w, 0.0, 1.0) > temp_187 ? 1.0 : 0.0);
    temp_917 = fma(temp_189, temp_505 + -0.0399999991, 0.0399999991);
    temp_918 = fma(temp_189, temp_504 + -0.0399999991, 0.0399999991);
    temp_919 = temp_250 * temp_904;
    temp_920 = temp_250 * fma(temp_904, 0.800000012, 0.200000003);
    temp_921 = temp_468 * temp_503;
    temp_922 = temp_468 * temp_505;
    temp_923 = clamp(temp_918 * 50.0, 0.0, 1.0);
    temp_924 = clamp(0.0 + fma((-(temp_529)), temp_317, fma((-(temp_528)), temp_314, (-(temp_527 * temp_312)))), 0.0, 1.0);
    temp_925 = min(int(fp_s2.data[int(uint(temp_912) >> 2)]), floatBitsToInt(fp_c6.data[113].x)) + 1;
    temp_926 = temp_905;
    temp_927 = temp_906;
    temp_928 = temp_907;
    temp_929 = temp_905;
    if (!(temp_925 > 0))
    {
        temp_930 = 1.0;
        temp_931 = 0.0;
        temp_932 = 0.0;
        temp_933 = 0.0;
        temp_934 = 0.0;
        temp_935 = 0.0;
        temp_936 = 0.0;
    }
    else
    {
        temp_937 = 0;
        temp_938 = 0.0;
        temp_939 = 0.0;
        temp_940 = 0.0;
        temp_941 = 0.0;
        temp_942 = 0.0;
        temp_943 = 0.0;
        temp_944 = 0.0;
        temp_945 = 0.0;
        temp_946 = 0;
        temp_947 = 0.0;
        temp_948 = 0;
        temp_949 = 0;
        temp_950 = 0;
        temp_951 = 0.0;
        temp_952 = 0.0;
        temp_953 = 0.0;
        temp_954 = 0;
        temp_955 = 0.0;
        temp_956 = 0;
        temp_957 = 0.0;
        temp_958 = 0.0;
        temp_959 = 0.0;
        temp_960 = 0.0;
        temp_961 = 0.0;
        temp_962 = 0.0;
        temp_963 = 0.0;
        temp_964 = 0.0;
        temp_965 = 0.0;
        temp_966 = 0.0;
        temp_967 = 0.0;
        temp_968 = 1.0;
        do
        {
            temp_969 = temp_937;
            temp_970 = temp_938;
            temp_971 = temp_939;
            temp_972 = temp_940;
            temp_973 = temp_941;
            temp_974 = temp_942;
            temp_975 = temp_943;
            temp_976 = temp_944;
            temp_977 = temp_945;
            temp_978 = floatBitsToInt(temp_926);
            temp_979 = temp_946;
            temp_980 = temp_947;
            temp_981 = temp_948;
            temp_982 = temp_949;
            temp_983 = temp_950;
            temp_984 = temp_951;
            temp_985 = temp_952;
            temp_986 = temp_953;
            temp_987 = temp_954;
            temp_988 = temp_955;
            temp_989 = temp_956;
            temp_990 = temp_957;
            temp_991 = temp_958;
            temp_992 = temp_927;
            temp_993 = temp_959;
            temp_994 = temp_960;
            temp_995 = temp_961;
            temp_996 = temp_962;
            temp_997 = temp_963;
            temp_998 = temp_964;
            temp_999 = temp_965;
            temp_1000 = temp_966;
            temp_1001 = temp_967;
            temp_1002 = temp_928;
            temp_1003 = floatBitsToInt(temp_968);
            temp_1004 = temp_969 != 0;
            temp_1005 = temp_970;
            temp_1006 = temp_971;
            temp_1007 = temp_972;
            temp_1008 = temp_973;
            temp_1009 = temp_974;
            temp_1010 = temp_975;
            temp_1011 = temp_976;
            temp_1012 = temp_977;
            temp_1013 = temp_978;
            temp_1014 = intBitsToFloat(temp_979);
            temp_1015 = temp_980;
            temp_1016 = intBitsToFloat(temp_981);
            temp_1017 = intBitsToFloat(temp_982);
            temp_1018 = intBitsToFloat(temp_983);
            temp_1019 = temp_984;
            temp_1020 = temp_985;
            temp_1021 = temp_986;
            temp_1022 = intBitsToFloat(temp_987);
            temp_1023 = temp_988;
            temp_1024 = intBitsToFloat(temp_989);
            temp_1025 = temp_990;
            temp_1026 = temp_991;
            temp_1027 = temp_993;
            temp_1028 = temp_994;
            temp_1029 = temp_996;
            temp_1030 = temp_1002;
            temp_1031 = temp_1003;
            temp_1032 = temp_992;
            temp_1033 = temp_995;
            temp_1034 = temp_997;
            temp_1035 = temp_998;
            temp_1036 = temp_999;
            temp_1037 = temp_1000;
            temp_1038 = temp_1001;
            if (!temp_1004)
            {
                temp_1039 = (-(temp_528)) + (-(fp_c6.data[23].y));
                temp_1040 = (-(temp_527)) + (-(fp_c6.data[23].x));
                temp_1041 = (-(temp_529)) + (-(fp_c6.data[23].z));
                temp_1042 = inversesqrt(fma(temp_1041, temp_1041, fma(temp_1040, temp_1040, temp_1039 * temp_1039)));
                temp_1043 = temp_1039 * temp_1042;
                temp_1044 = temp_1040 * temp_1042;
                temp_1045 = temp_1041 * temp_1042;
                temp_1046 = fma(temp_317, (-(fp_c6.data[23].z)), fma(temp_312, (-(fp_c6.data[23].x)), temp_314 * (-(fp_c6.data[23].y))));
                temp_1005 = clamp(fma(min(min((-(clamp(fma((-(clamp(((-(temp_18)) + (-(fp_c6.data[62].z))) * (1.0 / (fp_c6.data[62].w + (-(fp_c6.data[62].z)))), 0.0, 1.0))), temp_224 + -1.0, fma((-(temp_916)), clamp(((-(temp_18)) + (-(fp_c6.data[62].x))) * (1.0 / (fp_c6.data[62].y + (-(fp_c6.data[62].x)))), 0.0, 1.0), temp_916)), 0.0, 1.0))) + 1.0, (-(max(0.0, temp_903))) + 1.0), 1.0), (-(clamp(fma(clamp(((-(temp_18)) + (-(fp_c6.data[61].x))) * fp_c6.data[61].y, 0.0, 1.0) * fp_c3.data[41].x, (-(temp_911)) + 1.0, ((-(temp_910)) + 1.0) * fp_c3.data[41].y), 0.0, 1.0))) + 1.0, fp_c7.data[0].z), 0.0, 1.0) * fp_c7.data[0].y;
                temp_1006 = 0.0;
                temp_1007 = 1.0;
                temp_1008 = temp_924;
                temp_1009 = clamp(0.0 + temp_1046, 0.0, 1.0);
                temp_1010 = clamp(fma(temp_1045, (-(fp_c6.data[23].z)), fma(temp_1044, (-(fp_c6.data[23].x)), temp_1043 * (-(fp_c6.data[23].y)))), 0.0, 1.0);
                temp_1011 = 1.0;
                temp_1012 = temp_44;
                temp_1047 = 1;
                temp_1026 = clamp(fma(temp_317, temp_1045, fma(temp_312, temp_1044, temp_314 * temp_1043)), 0.0, 1.0);
                temp_1027 = temp_1046;
                temp_1028 = temp_42;
                temp_1029 = temp_43;
            }
            else
            {
                temp_1048 = int(fp_s2.data[int(uint(temp_912 + 4) >> 2)]) + 0x3FFFFFFF + temp_969 + floatBitsToInt(fp_c3.data[149].x) << 2;
                temp_1049 = uintBitsToFloat(fp_s2.data[int(uint(temp_1048) >> 2)]);
                temp_1050 = uintBitsToFloat(fp_s3.data[int(uint(floatBitsToInt(temp_1049) * 96 + 16) >> 2)]);
                temp_1030 = floatBitsToInt(fp_c0.data[81].y) + (uint(temp_1048 + floatBitsToInt(fp_c0.data[81].x)) < uint(temp_1048) ? 1 : 0);
                if (!(floatBitsToInt(temp_1050) != 5))
                {
                    temp_1047 = 0;
                }
                else
                {
                    temp_1051 = floatBitsToInt(temp_1049) * 96 + 32;
                    temp_1052 = temp_1051 + 16;
                    temp_1053 = temp_1051 + 32;
                    temp_1054 = temp_1051 + 48;
                    temp_1055 = uintBitsToFloat(fp_s3.data[int(uint(temp_1051 + 64 + 4) >> 2)]);
                    temp_1056 = uintBitsToFloat(fp_s3.data[int(uint(temp_1051) >> 2)]);
                    temp_1057 = uintBitsToFloat(fp_s3.data[int(uint(temp_1051 + 4) >> 2)]);
                    temp_1058 = uintBitsToFloat(fp_s3.data[int(uint(temp_1051 + 8) >> 2)]);
                    temp_1059 = uintBitsToFloat(fp_s3.data[int(uint(temp_1051 + 12) >> 2)]);
                    temp_1060 = uintBitsToFloat(fp_s3.data[int(uint(temp_1052) >> 2)]);
                    temp_1061 = uintBitsToFloat(fp_s3.data[int(uint(temp_1052 + 4) >> 2)]);
                    temp_1062 = uintBitsToFloat(fp_s3.data[int(uint(temp_1052 + 8) >> 2)]);
                    temp_1063 = uintBitsToFloat(fp_s3.data[int(uint(temp_1052 + 12) >> 2)]);
                    temp_1064 = uintBitsToFloat(fp_s3.data[int(uint(temp_1053) >> 2)]);
                    temp_1065 = uintBitsToFloat(fp_s3.data[int(uint(temp_1053 + 4) >> 2)]);
                    temp_1066 = uintBitsToFloat(fp_s3.data[int(uint(temp_1053 + 8) >> 2)]);
                    temp_1067 = uintBitsToFloat(fp_s3.data[int(uint(temp_1053 + 12) >> 2)]);
                    temp_1068 = uintBitsToFloat(fp_s3.data[int(uint(temp_1054 + 12) >> 2)]);
                    temp_1069 = temp_1063;
                    temp_1070 = temp_1067;
                    temp_1071 = temp_1068;
                    temp_1028 = temp_1056;
                    temp_1029 = temp_1057;
                    if (!(floatBitsToInt(temp_1050) != 0))
                    {
                        temp_1072 = temp_20 + (-(temp_1061));
                        temp_1073 = temp_65 + (-(temp_1060));
                        temp_1074 = temp_67 + (-(temp_1062));
                        temp_1075 = fma(temp_1074, temp_1074, fma(temp_1073, temp_1073, temp_1072 * temp_1072));
                        temp_1076 = temp_1072 * inversesqrt(temp_1075);
                        temp_1077 = temp_1073 * inversesqrt(temp_1075);
                        temp_1078 = temp_1074 * inversesqrt(temp_1075);
                        temp_1079 = (-(temp_528)) + (-(temp_1076));
                        temp_1080 = (-(temp_527)) + (-(temp_1077));
                        temp_1081 = (-(temp_529)) + (-(temp_1078));
                        temp_1082 = inversesqrt(fma(temp_1081, temp_1081, fma(temp_1080, temp_1080, temp_1079 * temp_1079)));
                        temp_1083 = temp_1059 * sqrt(temp_1075) * (temp_1059 * sqrt(temp_1075));
                        temp_1084 = temp_1079 * temp_1082;
                        temp_1085 = temp_1080 * temp_1082;
                        temp_1086 = temp_1081 * temp_1082;
                        temp_1087 = fma(temp_317, (-(temp_1078)), fma(temp_312, (-(temp_1077)), temp_314 * (-(temp_1076))));
                        temp_1088 = clamp(fma((-(temp_1083)), temp_1083, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1083)), temp_1083, 1.0), 0.0, 1.0) * (1.0 / fma(temp_1066, temp_1075, fma(temp_1065, sqrt(temp_1075), temp_1064)));
                        temp_1089 = clamp(fma((-(temp_1078)), temp_1086, fma((-(temp_1077)), temp_1085, temp_1076 * (-(temp_1084)))), 0.0, 1.0);
                        temp_1090 = clamp(fma(temp_317, temp_1086, fma(temp_312, temp_1085, temp_314 * temp_1084)), 0.0, 1.0);
                        temp_1091 = clamp(0.0 + temp_1087, 0.0, 1.0);
                        temp_1005 = 1.0;
                        temp_1006 = 0.0;
                        temp_1007 = temp_1088;
                        temp_1008 = temp_924;
                        temp_1009 = temp_1091;
                        temp_1010 = temp_1089;
                        temp_1011 = temp_1088;
                        temp_1012 = temp_1058;
                        temp_1013 = floatBitsToInt(temp_1086);
                        temp_1014 = temp_1089;
                        temp_1015 = temp_924;
                        temp_1016 = temp_1091;
                        temp_1017 = temp_1056;
                        temp_1018 = temp_1057;
                        temp_1019 = temp_1058;
                        temp_1020 = 1.0;
                        temp_1021 = 0.0;
                        temp_1022 = temp_1087;
                        temp_1023 = temp_1088;
                        temp_1024 = temp_1090;
                        temp_1025 = temp_1088;
                        temp_1047 = 1;
                        temp_1026 = temp_1090;
                        temp_1027 = temp_1087;
                        temp_1030 = floatBitsToInt(temp_1079);
                    }
                    else if (!(floatBitsToInt(temp_1050) != 1))
                    {
                        temp_1092 = temp_20 + (-(temp_1061));
                        temp_1093 = temp_65 + (-(temp_1060));
                        temp_1094 = temp_67 + (-(temp_1062));
                        temp_1095 = fma(temp_1094, temp_1094, fma(temp_1093, temp_1093, temp_1092 * temp_1092));
                        temp_1096 = temp_1092 * inversesqrt(temp_1095);
                        temp_1097 = temp_1093 * inversesqrt(temp_1095);
                        temp_1098 = temp_1094 * inversesqrt(temp_1095);
                        temp_1099 = (-(temp_528)) + (-(temp_1096));
                        temp_1100 = (-(temp_527)) + (-(temp_1097));
                        temp_1101 = (-(temp_529)) + (-(temp_1098));
                        temp_1102 = fma(uintBitsToFloat(fp_s3.data[int(uint(temp_1054 + 8) >> 2)]), temp_1098, fma(uintBitsToFloat(fp_s3.data[int(uint(temp_1054) >> 2)]), temp_1097, uintBitsToFloat(fp_s3.data[int(uint(temp_1054 + 4) >> 2)]) * temp_1096));
                        temp_1103 = clamp(sqrt(temp_1095) * (1.0 / temp_1055), 0.0, 1.0);
                        temp_1104 = !(temp_1102 < temp_1067);
                        temp_1105 = inversesqrt(fma(temp_1101, temp_1101, fma(temp_1100, temp_1100, temp_1099 * temp_1099)));
                        temp_1106 = temp_1103 * temp_1103;
                        temp_1107 = temp_1099 * temp_1105;
                        temp_1108 = temp_1100 * temp_1105;
                        temp_1109 = temp_1101 * temp_1105;
                        temp_1110 = temp_1096;
                        temp_1111 = temp_1102;
                        temp_1112 = temp_1105;
                        if (!temp_1104)
                        {
                            temp_1110 = 0.0;
                        }
                        temp_1113 = temp_1110;
                        temp_1114 = temp_1113;
                        temp_1115 = temp_1113;
                        if (!(!temp_1104))
                        {
                            temp_1116 = !(temp_1063 < temp_1102);
                            if (temp_1116)
                            {
                                temp_1069 = temp_1063 + (-(temp_1067));
                                temp_1070 = (-(temp_1067)) + temp_1102;
                            }
                            temp_1117 = temp_1069;
                            temp_1118 = temp_1070;
                            temp_1119 = temp_1113;
                            temp_1120 = temp_1118;
                            if (temp_1116)
                            {
                                temp_1119 = 1.0 / temp_1117;
                            }
                            temp_1121 = temp_1119;
                            if (temp_1116)
                            {
                                temp_1114 = temp_1121;
                            }
                            temp_1122 = temp_1114;
                            temp_1123 = temp_1122;
                            if (temp_1116)
                            {
                                temp_1120 = clamp(temp_1118 * temp_1122, 0.0, 1.0);
                            }
                            temp_1124 = temp_1120;
                            if (!temp_1116)
                            {
                                temp_1123 = 1.0;
                            }
                            temp_1125 = temp_1123;
                            temp_1126 = temp_1102;
                            temp_1127 = temp_1125;
                            if (temp_1116)
                            {
                                temp_1126 = log2(abs(temp_1124));
                            }
                            temp_1128 = temp_1126;
                            if (temp_1116)
                            {
                                temp_1111 = temp_1128;
                            }
                            temp_1129 = temp_1111;
                            if (temp_1116)
                            {
                                temp_1071 = temp_1068 * temp_1129;
                            }
                            temp_1130 = temp_1071;
                            temp_1131 = temp_1125;
                            if (temp_1116)
                            {
                                temp_1131 = exp2(temp_1130);
                            }
                            temp_1132 = temp_1131;
                            if (temp_1116)
                            {
                                temp_1127 = temp_1132;
                            }
                            temp_1133 = temp_1127;
                            temp_1115 = temp_1133;
                        }
                        temp_1134 = temp_1115;
                        temp_1135 = temp_1134 > 0.0;
                        temp_1136 = fma(temp_312, (-(temp_1097)), temp_314 * (-(temp_1096)));
                        temp_1137 = fma((-(temp_1097)), temp_1108, temp_1096 * (-(temp_1107)));
                        temp_1138 = fma(temp_317, (-(temp_1098)), temp_1136);
                        temp_1139 = clamp(fma((-(temp_1098)), temp_1109, temp_1137), 0.0, 1.0);
                        temp_1140 = clamp(fma(temp_317, temp_1109, fma(temp_312, temp_1108, temp_314 * temp_1107)), 0.0, 1.0);
                        temp_1012 = temp_1058;
                        temp_1013 = floatBitsToInt(temp_1137);
                        temp_1014 = temp_1139;
                        temp_1017 = temp_1056;
                        temp_1018 = temp_1057;
                        temp_1019 = temp_1058;
                        temp_1022 = temp_1138;
                        temp_1024 = temp_1140;
                        temp_1030 = floatBitsToInt(temp_1136);
                        if (!temp_1135)
                        {
                            temp_1112 = 0.0;
                        }
                        temp_1141 = temp_1112;
                        temp_1142 = temp_1141;
                        if (!(!temp_1135))
                        {
                            temp_1143 = temp_1059 * sqrt(temp_1095) * (temp_1059 * sqrt(temp_1095));
                            temp_1142 = clamp(fma((-(temp_1143)), temp_1143, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1143)), temp_1143, 1.0), 0.0, 1.0) * (1.0 / fma(temp_1066, temp_1095, fma(temp_1065, sqrt(temp_1095), temp_1064))) * temp_1134;
                        }
                        temp_1144 = temp_1142;
                        temp_1145 = (temp_1055 != 0.0 ? temp_1106 * (temp_1106 * temp_1106) * fma(temp_1103, -6.0, 7.0) : 1.0) * temp_1144;
                        temp_1146 = clamp(0.0 + temp_1138, 0.0, 1.0);
                        temp_1005 = 1.0;
                        temp_1006 = 0.0;
                        temp_1007 = temp_1145;
                        temp_1008 = temp_924;
                        temp_1009 = temp_1146;
                        temp_1010 = temp_1139;
                        temp_1011 = temp_1145;
                        temp_1015 = temp_924;
                        temp_1016 = temp_1146;
                        temp_1020 = 1.0;
                        temp_1021 = 0.0;
                        temp_1023 = temp_1145;
                        temp_1025 = temp_1145;
                        temp_1047 = 1;
                        temp_1026 = temp_1140;
                        temp_1027 = temp_1138;
                    }
                    else if (!(floatBitsToInt(temp_1050) != 2))
                    {
                        temp_1147 = temp_20 + (-(temp_1061));
                        temp_1148 = temp_65 + (-(temp_1060));
                        temp_1149 = temp_67 + (-(temp_1062));
                        temp_1150 = fma(temp_1149, temp_1149, fma(temp_1148, temp_1148, temp_1147 * temp_1147));
                        temp_1151 = fma((-(temp_529)), temp_317, fma((-(temp_528)), temp_314, (-(temp_527 * temp_312)))) * 2.0;
                        temp_1152 = fma(temp_312, temp_1151, temp_527);
                        temp_1153 = temp_1148 * inversesqrt(temp_1150);
                        temp_1154 = temp_1147 * inversesqrt(temp_1150);
                        temp_1155 = temp_1149 * inversesqrt(temp_1150);
                        temp_1156 = fma(temp_314, temp_1151, temp_528);
                        temp_1157 = fma(temp_317, temp_1151, temp_529);
                        temp_1158 = sqrt(temp_1150) * temp_1153;
                        temp_1159 = sqrt(temp_1150) * temp_1154;
                        temp_1160 = sqrt(temp_1150) * temp_1155;
                        temp_1161 = fma((-(temp_1160)), temp_1157, fma((-(temp_1159)), temp_1156, (-(temp_1158 * temp_1152))));
                        temp_1162 = fma(temp_1156, temp_1161, temp_1159);
                        temp_1163 = fma(temp_1152, temp_1161, temp_1158);
                        temp_1164 = fma(temp_1157, temp_1161, temp_1160);
                        temp_1165 = fma(temp_317, (-(temp_1155)), fma(temp_312, (-(temp_1153)), temp_314 * (-(temp_1154))));
                        temp_1166 = temp_1063 * sqrt(temp_1150);
                        temp_1167 = max((-(abs(temp_1165))) + 1.0, 9.99999997E-07);
                        temp_1168 = max(temp_1166, 1.0);
                        temp_1169 = temp_1168 * temp_1168;
                        temp_1170 = clamp(0.0 + 1.0 / (temp_1063 * sqrt(fma(temp_1164, temp_1164, fma(temp_1163, temp_1163, temp_1162 * temp_1162)))), 0.0, 1.0);
                        temp_1171 = fma(temp_1162, temp_1170, (-(temp_1159)));
                        temp_1172 = fma(temp_1163, temp_1170, (-(temp_1158)));
                        temp_1173 = fma(temp_1164, temp_1170, (-(temp_1160)));
                        temp_1174 = inversesqrt(fma(temp_1173, temp_1173, fma(temp_1172, temp_1172, temp_1171 * temp_1171)));
                        temp_1175 = temp_1059 * sqrt(temp_1150) * (temp_1059 * sqrt(temp_1150));
                        temp_1176 = temp_1171 * temp_1174;
                        temp_1177 = temp_1172 * temp_1174;
                        temp_1178 = temp_1173 * temp_1174;
                        temp_1179 = (-(temp_528)) + temp_1176;
                        temp_1180 = (-(temp_527)) + temp_1177;
                        temp_1181 = (-(temp_529)) + temp_1178;
                        temp_1182 = fma(temp_1181, temp_1181, fma(temp_1180, temp_1180, temp_1179 * temp_1179));
                        temp_1183 = fma(temp_312, temp_1177, temp_314 * temp_1176);
                        temp_1184 = clamp(fma(temp_317, temp_1178, temp_1183), 0.0, 1.0);
                        temp_1185 = temp_1169 * (temp_1167 * ((-(sqrt((-(exp2(1.0 / temp_1167 * -3.14159274 * log2(abs(temp_1168))))) + 1.0))) + 1.0) * 0.5);
                        temp_1186 = clamp(fma((-(temp_1175)), temp_1175, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1175)), temp_1175, 1.0), 0.0, 1.0) * (1.0 / temp_1169);
                        temp_1187 = temp_915 * (1.0 / clamp(fma(1.0 / temp_1166, 0.333333343, temp_915), 0.0, 1.0)) * (temp_915 * (1.0 / clamp(fma(1.0 / temp_1166, 0.333333343, temp_915), 0.0, 1.0))) * temp_1186;
                        temp_1188 = temp_1179 * inversesqrt(temp_1182);
                        temp_1189 = temp_1180 * inversesqrt(temp_1182);
                        temp_1190 = temp_1181 * inversesqrt(temp_1182);
                        temp_1191 = clamp(fma(temp_1178, temp_1190, fma(temp_1177, temp_1189, temp_1176 * temp_1188)), 0.0, 1.0);
                        temp_1192 = clamp(fma(temp_317, temp_1190, fma(temp_312, temp_1189, temp_314 * temp_1188)), 0.0, 1.0);
                        temp_1005 = 1.0;
                        temp_1006 = temp_1185;
                        temp_1007 = temp_1186;
                        temp_1008 = temp_924;
                        temp_1009 = temp_1184;
                        temp_1010 = temp_1191;
                        temp_1011 = temp_1187;
                        temp_1012 = temp_1058;
                        temp_1013 = floatBitsToInt(temp_1182);
                        temp_1014 = temp_1191;
                        temp_1015 = temp_924;
                        temp_1016 = temp_1184;
                        temp_1017 = temp_1056;
                        temp_1018 = temp_1057;
                        temp_1019 = temp_1058;
                        temp_1020 = 1.0;
                        temp_1021 = temp_1185;
                        temp_1022 = temp_1165;
                        temp_1023 = temp_1186;
                        temp_1024 = temp_1192;
                        temp_1025 = temp_1187;
                        temp_1047 = 1;
                        temp_1026 = temp_1192;
                        temp_1027 = temp_1165;
                        temp_1030 = floatBitsToInt(temp_1183);
                    }
                    else
                    {
                        temp_1193 = int(min(uint(floatBitsToInt(temp_1050) + -100), 4u)) << 2;
                        temp_1194 = uint(temp_1193 + 32) >> 2;
                        temp_1195 = fp_c1.data[int(temp_1194 >> 2)][int(temp_1194) & 3];
                        temp_1013 = temp_1193;
                        temp_1030 = floatBitsToInt(temp_1195) >> 31;
                        if (!(floatBitsToInt(temp_1195) == 0x70E0))
                        {
                            temp_1196 = floatBitsToInt(temp_1195) == 0x7780;
                            if (!temp_1196)
                            {
                                temp_1197 = true;
                            }
                        }
                        if (!temp_1196)
                        {
                            if (!temp_1197)
                            {
                                temp_1198 = temp_20 + (-(temp_1061));
                                temp_1199 = temp_65 + (-(temp_1060));
                                temp_1200 = temp_67 + (-(temp_1062));
                                temp_1201 = fma(temp_1200, temp_1200, fma(temp_1199, temp_1199, temp_1198 * temp_1198));
                                temp_1202 = fma((-(temp_529)), temp_317, fma((-(temp_528)), temp_314, (-(temp_527 * temp_312)))) * 2.0;
                                temp_1203 = fma(temp_312, temp_1202, temp_527);
                                temp_1204 = fma(temp_314, temp_1202, temp_528);
                                temp_1205 = fma(temp_317, temp_1202, temp_529);
                                temp_1206 = temp_1199 * inversesqrt(temp_1201);
                                temp_1207 = temp_1198 * inversesqrt(temp_1201);
                                temp_1208 = temp_1200 * inversesqrt(temp_1201);
                                temp_1209 = sqrt(temp_1201) * temp_1206;
                                temp_1210 = sqrt(temp_1201) * temp_1207;
                                temp_1211 = sqrt(temp_1201) * temp_1208;
                                temp_1212 = fma((-(temp_1211)), temp_1205, fma((-(temp_1210)), temp_1204, (-(temp_1209 * temp_1203))));
                                temp_1213 = fma(temp_1204, temp_1212, temp_1210);
                                temp_1214 = fma(temp_1203, temp_1212, temp_1209);
                                temp_1215 = fma(temp_1205, temp_1212, temp_1211);
                                temp_1216 = 1.0 / fma(max((-(temp_1055)) + sqrt(temp_1201), 0.00100000005), max((-(temp_1055)) + sqrt(temp_1201), 0.00100000005), 1.0);
                                temp_1217 = clamp(0.0 + 1.0 / (temp_1063 * sqrt(fma(temp_1215, temp_1215, fma(temp_1214, temp_1214, temp_1213 * temp_1213)))), 0.0, 1.0);
                                temp_1218 = fma(temp_1213, temp_1217, (-(temp_1210)));
                                temp_1219 = fma(temp_1214, temp_1217, (-(temp_1209)));
                                temp_1220 = fma(temp_1215, temp_1217, (-(temp_1211)));
                                temp_1221 = temp_1059 * sqrt(temp_1201) * (temp_1059 * sqrt(temp_1201));
                                temp_1222 = clamp(fma((-(temp_1221)), temp_1221, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1221)), temp_1221, 1.0), 0.0, 1.0);
                                temp_1223 = inversesqrt(fma(temp_1220, temp_1220, fma(temp_1219, temp_1219, temp_1218 * temp_1218)));
                                temp_1224 = temp_1218 * temp_1223;
                                temp_1225 = temp_1219 * temp_1223;
                                temp_1226 = temp_1220 * temp_1223;
                                temp_1227 = (-(temp_528)) + temp_1224;
                                temp_1228 = (-(temp_527)) + temp_1225;
                                temp_1229 = (-(temp_529)) + temp_1226;
                                temp_1230 = fma(temp_317, (-(temp_1208)), fma(temp_312, (-(temp_1206)), temp_314 * (-(temp_1207))));
                                temp_1231 = inversesqrt(fma(temp_1229, temp_1229, fma(temp_1228, temp_1228, temp_1227 * temp_1227)));
                                temp_1232 = temp_1222 * temp_1216;
                                temp_1233 = temp_1222 * (temp_915 * (1.0 / clamp(fma(1.0 / (temp_1063 * sqrt(temp_1201)), 0.333333343, temp_915), 0.0, 1.0)) * (temp_915 * (1.0 / clamp(fma(1.0 / (temp_1063 * sqrt(temp_1201)), 0.333333343, temp_915), 0.0, 1.0))) * (fma(clamp(fma(temp_483, 2.12765956, -0.0638297871), 0.0, 1.0), 0.670000017, 0.0299999993) * temp_1216));
                                temp_1234 = temp_1227 * temp_1231;
                                temp_1235 = temp_1228 * temp_1231;
                                temp_1236 = temp_1229 * temp_1231;
                                temp_1237 = clamp(fma(temp_317, temp_1226, fma(temp_312, temp_1225, temp_314 * temp_1224)), 0.0, 1.0);
                                temp_1238 = fma(temp_312, temp_1235, temp_314 * temp_1234);
                                temp_1239 = clamp(fma(temp_1226, temp_1236, fma(temp_1225, temp_1235, temp_1224 * temp_1234)), 0.0, 1.0);
                                temp_1240 = clamp(fma(temp_317, temp_1236, temp_1238), 0.0, 1.0);
                                temp_1005 = 1.0;
                                temp_1006 = 0.0;
                                temp_1007 = temp_1232;
                                temp_1008 = temp_924;
                                temp_1009 = temp_1237;
                                temp_1010 = temp_1239;
                                temp_1011 = temp_1233;
                                temp_1012 = temp_1058;
                                temp_1013 = 0x40082B93;
                                temp_1014 = temp_1239;
                                temp_1015 = temp_924;
                                temp_1016 = temp_1237;
                                temp_1017 = temp_1056;
                                temp_1018 = temp_1057;
                                temp_1019 = temp_1058;
                                temp_1020 = 1.0;
                                temp_1021 = 0.0;
                                temp_1022 = temp_1230;
                                temp_1023 = temp_1232;
                                temp_1024 = temp_1240;
                                temp_1025 = temp_1233;
                                temp_1047 = 1;
                                temp_1026 = temp_1240;
                                temp_1027 = temp_1230;
                                temp_1030 = floatBitsToInt(temp_1238);
                            }
                        }
                        if (false || temp_1197 || temp_1196)
                        {
                            if (!temp_1197 || temp_1196)
                            {
                                temp_1196 = false;
                                temp_1241 = -0.0 + unpackHalf2x16(floatBitsToUint(temp_1058)).x;
                                temp_1242 = temp_20 * (-0.0 + unpackHalf2x16(floatBitsToUint(temp_1060)).y);
                                temp_1243 = abs(-0.0 + unpackHalf2x16(floatBitsToUint(temp_1059)).y + fma(temp_67, -0.0 + unpackHalf2x16(floatBitsToUint(temp_1059)).x, fma(temp_65, temp_1241, temp_20 * (-0.0 + unpackHalf2x16(floatBitsToUint(temp_1058)).y)))) * 2.0;
                                temp_1244 = abs(-0.0 + unpackHalf2x16(floatBitsToUint(temp_1061)).y + fma(temp_67, -0.0 + unpackHalf2x16(floatBitsToUint(temp_1061)).x, fma(temp_65, -0.0 + unpackHalf2x16(floatBitsToUint(temp_1060)).x, temp_1242))) * 2.0;
                                temp_1245 = abs(-0.0 + unpackHalf2x16(floatBitsToUint(temp_1057)).y + fma(temp_67, -0.0 + unpackHalf2x16(floatBitsToUint(temp_1057)).x, fma(temp_65, -0.0 + unpackHalf2x16(floatBitsToUint(temp_1056)).x, temp_20 * (-0.0 + unpackHalf2x16(floatBitsToUint(temp_1056)).y)))) * 2.0;
                                temp_1013 = floatBitsToInt(temp_1242);
                                temp_1030 = floatBitsToInt(temp_1241);
                            }
                            if (!(temp_1245 <= 1.0 && !(!(temp_1243 <= 1.0)) && temp_1244 <= 1.0) && !temp_1197)
                            {
                                temp_1005 = 0.0;
                                temp_1006 = 0.0;
                                temp_1007 = 0.0;
                                temp_1008 = 0.0;
                                temp_1009 = 0.0;
                                temp_1010 = 0.0;
                                temp_1011 = 0.0;
                                temp_1012 = 0.0;
                                temp_1014 = 0.0;
                                temp_1015 = 0.0;
                                temp_1016 = 0.0;
                                temp_1017 = 0.0;
                                temp_1018 = 0.0;
                                temp_1019 = 0.0;
                                temp_1020 = 0.0;
                                temp_1021 = 0.0;
                                temp_1022 = 0.0;
                                temp_1023 = 0.0;
                                temp_1024 = 0.0;
                                temp_1025 = 0.0;
                                temp_1047 = 0;
                                temp_1026 = 0.0;
                                temp_1027 = 0.0;
                                temp_1028 = 0.0;
                                temp_1029 = 0.0;
                            }
                            else
                            {
                                if (!temp_1197)
                                {
                                    temp_1246 = float(int(floatBitsToUint(temp_1062) >> 8) & 255);
                                    temp_1247 = float(floatBitsToInt(temp_1062) & 255);
                                    temp_1248 = float(int(floatBitsToUint(temp_1062) >> 16) & 255);
                                    temp_1005 = 0.0;
                                    temp_1006 = 0.0;
                                    temp_1007 = 0.0;
                                    temp_1008 = 0.0;
                                    temp_1009 = 0.0;
                                    temp_1010 = 0.0;
                                    temp_1011 = 0.0;
                                    temp_1012 = 0.0;
                                    temp_1014 = 0.0;
                                    temp_1015 = 0.0;
                                    temp_1016 = 0.0;
                                    temp_1017 = 0.0;
                                    temp_1018 = 0.0;
                                    temp_1019 = 0.0;
                                    temp_1020 = 0.0;
                                    temp_1021 = 0.0;
                                    temp_1022 = 0.0;
                                    temp_1023 = 0.0;
                                    temp_1024 = 0.0;
                                    temp_1025 = 0.0;
                                    temp_1047 = 0;
                                    temp_1026 = 0.0;
                                    temp_1027 = 0.0;
                                    temp_1028 = 0.0;
                                    temp_1029 = 0.0;
                                    temp_1031 = floatBitsToInt(fma(clamp(0.0 + sqrt(fma(clamp(fma(temp_1248, -0.00392156886, temp_1244) * (1.0 / (((-(temp_1248)) + float(int(floatBitsToUint(temp_1063) >> 16) & 255)) * 0.00392156886)), 0.0, 1.0), clamp(fma(temp_1248, -0.00392156886, temp_1244) * (1.0 / (((-(temp_1248)) + float(int(floatBitsToUint(temp_1063) >> 16) & 255)) * 0.00392156886)), 0.0, 1.0), fma(clamp(fma(temp_1247, -0.00392156886, temp_1245) * (1.0 / (((-(temp_1247)) + float(floatBitsToInt(temp_1063) & 255)) * 0.00392156886)), 0.0, 1.0), clamp(fma(temp_1247, -0.00392156886, temp_1245) * (1.0 / (((-(temp_1247)) + float(floatBitsToInt(temp_1063) & 255)) * 0.00392156886)), 0.0, 1.0), clamp(fma(temp_1246, -0.00392156886, temp_1243) * (1.0 / (((-(temp_1246)) + float(int(floatBitsToUint(temp_1063) >> 8) & 255)) * 0.00392156886)), 0.0, 1.0) * clamp(fma(temp_1246, -0.00392156886, temp_1243) * (1.0 / (((-(temp_1246)) + float(int(floatBitsToUint(temp_1063) >> 8) & 255)) * 0.00392156886)), 0.0, 1.0)))), 0.0, 1.0), (-(temp_1064)) + 1.0, temp_1064));
                                }
                                if (false || temp_1197)
                                {
                                    temp_1197 = false;
                                    if (!(!(floatBitsToInt(temp_1050) != 103)))
                                    {
                                        temp_1005 = temp_985;
                                        temp_1006 = temp_986;
                                        temp_1007 = temp_988;
                                        temp_1008 = temp_980;
                                        temp_1009 = intBitsToFloat(temp_981);
                                        temp_1010 = intBitsToFloat(temp_979);
                                        temp_1011 = temp_990;
                                        temp_1012 = temp_984;
                                        temp_1047 = 0;
                                        temp_1026 = intBitsToFloat(temp_989);
                                        temp_1027 = intBitsToFloat(temp_987);
                                        temp_1028 = intBitsToFloat(temp_982);
                                        temp_1029 = intBitsToFloat(temp_983);
                                    }
                                    else
                                    {
                                        temp_1249 = temp_20 + (-(temp_1061));
                                        temp_1250 = temp_65 + (-(temp_1060));
                                        temp_1251 = temp_67 + (-(temp_1062));
                                        temp_1252 = inversesqrt(fma(temp_1251, temp_1251, fma(temp_1250, temp_1250, temp_1249 * temp_1249)));
                                        temp_1253 = clamp(fma(temp_1066, temp_1251, fma(temp_1064, temp_1250, temp_1065 * temp_1249)) * (1.0 / temp_1067), 0.0, 1.0);
                                        temp_1254 = (-(temp_65)) + fma(temp_1064, temp_1253, temp_1060);
                                        temp_1255 = (-(temp_20)) + fma(temp_1065, temp_1253, temp_1061);
                                        temp_1256 = (-(temp_67)) + fma(temp_1066, temp_1253, temp_1062);
                                        temp_1257 = temp_1249 * temp_1252;
                                        temp_1258 = temp_1250 * temp_1252;
                                        temp_1259 = temp_1251 * temp_1252;
                                        temp_1260 = (-(temp_528)) + (-(temp_1257));
                                        temp_1261 = (-(temp_527)) + (-(temp_1258));
                                        temp_1262 = (-(temp_529)) + (-(temp_1259));
                                        temp_1263 = inversesqrt(fma(temp_1262, temp_1262, fma(temp_1261, temp_1261, temp_1260 * temp_1260)));
                                        temp_1264 = max(fma(temp_1256, temp_1256, fma(temp_1254, temp_1254, temp_1255 * temp_1255)), 9.99999975E-05);
                                        temp_1265 = temp_1261 * temp_1263;
                                        temp_1266 = temp_1260 * temp_1263;
                                        temp_1267 = temp_1262 * temp_1263;
                                        temp_1268 = fma(temp_312, (-(temp_1258)), temp_314 * (-(temp_1257)));
                                        temp_1269 = temp_1059 * sqrt(temp_1264) * (temp_1059 * sqrt(temp_1264));
                                        temp_1270 = clamp(fma(temp_317, (-(temp_1259)), temp_1268), 0.0, 1.0);
                                        temp_1271 = clamp(fma((-(temp_1259)), temp_1267, fma((-(temp_1258)), temp_1265, temp_1257 * (-(temp_1266)))), 0.0, 1.0);
                                        temp_1272 = clamp(fma(temp_317, temp_1267, fma(temp_312, temp_1265, temp_314 * temp_1266)), 0.0, 1.0);
                                        temp_1273 = inversesqrt(temp_1264) * inversesqrt(temp_1264) * (clamp(fma((-(temp_1269)), temp_1269, 1.0), 0.0, 1.0) * clamp(fma((-(temp_1269)), temp_1269, 1.0), 0.0, 1.0));
                                        temp_1274 = fma(temp_317, temp_1256 * inversesqrt(temp_1264), fma(temp_312, temp_1254 * inversesqrt(temp_1264), temp_314 * (temp_1255 * inversesqrt(temp_1264))));
                                        temp_1005 = 1.0;
                                        temp_1006 = 0.0;
                                        temp_1007 = temp_1273;
                                        temp_1008 = temp_924;
                                        temp_1009 = temp_1270;
                                        temp_1010 = temp_1271;
                                        temp_1011 = 0.0;
                                        temp_1012 = temp_1058;
                                        temp_1013 = floatBitsToInt(temp_1250);
                                        temp_1014 = temp_1271;
                                        temp_1015 = temp_924;
                                        temp_1016 = temp_1270;
                                        temp_1017 = temp_1056;
                                        temp_1018 = temp_1057;
                                        temp_1019 = temp_1058;
                                        temp_1020 = 1.0;
                                        temp_1021 = 0.0;
                                        temp_1022 = temp_1274;
                                        temp_1023 = temp_1273;
                                        temp_1024 = temp_1272;
                                        temp_1025 = 0.0;
                                        temp_1047 = 1;
                                        temp_1026 = temp_1272;
                                        temp_1027 = temp_1274;
                                        temp_1030 = floatBitsToInt(temp_1268);
                                    }
                                }
                            }
                        }
                    }
                }
            }
            temp_1275 = temp_1005;
            temp_1276 = temp_1006;
            temp_1277 = temp_1007;
            temp_1278 = temp_1008;
            temp_1279 = temp_1009;
            temp_1280 = temp_1010;
            temp_1281 = temp_1011;
            temp_1282 = temp_1012;
            temp_1283 = temp_1013;
            temp_1284 = floatBitsToInt(temp_1014);
            temp_1285 = temp_1015;
            temp_1286 = floatBitsToInt(temp_1016);
            temp_1287 = floatBitsToInt(temp_1017);
            temp_1288 = floatBitsToInt(temp_1018);
            temp_1289 = temp_1019;
            temp_1290 = temp_1020;
            temp_1291 = temp_1021;
            temp_1292 = floatBitsToInt(temp_1022);
            temp_1293 = temp_1023;
            temp_1294 = floatBitsToInt(temp_1024);
            temp_1295 = temp_1025;
            temp_1296 = temp_1047;
            temp_1297 = temp_1026;
            temp_1298 = temp_1027;
            temp_1299 = temp_1028;
            temp_1300 = temp_1029;
            temp_1301 = temp_1030;
            temp_1302 = temp_1031;
            temp_938 = temp_1275;
            temp_939 = temp_1276;
            temp_940 = temp_1277;
            temp_941 = temp_1278;
            temp_942 = temp_1279;
            temp_943 = temp_1280;
            temp_944 = temp_1281;
            temp_945 = temp_1282;
            temp_946 = temp_1284;
            temp_947 = temp_1285;
            temp_948 = temp_1286;
            temp_949 = temp_1287;
            temp_950 = temp_1288;
            temp_951 = temp_1289;
            temp_952 = temp_1290;
            temp_953 = temp_1291;
            temp_954 = temp_1292;
            temp_955 = temp_1293;
            temp_956 = temp_1294;
            temp_957 = temp_1295;
            temp_958 = temp_1297;
            temp_959 = temp_1298;
            temp_960 = temp_1299;
            temp_962 = temp_1300;
            temp_968 = intBitsToFloat(temp_1302);
            temp_1303 = temp_1283;
            temp_1304 = temp_1301;
            temp_930 = intBitsToFloat(temp_1302);
            if (!(!((temp_1296 & 1) != 0)))
            {
                temp_1305 = fma(temp_483, 0.5, 0.5) * fma(temp_483, 0.5, 0.5) * 0.5;
                temp_1306 = (-(temp_1305)) + 1.0;
                temp_1307 = temp_1004 ? temp_920 : 1.0;
                temp_1308 = exp2(fma(temp_1280, -5.55472994, -6.98316002) * temp_1280);
                temp_1309 = clamp(0.0 + temp_1298, 0.0, 1.0) + temp_1276;
                temp_1310 = temp_1307 * temp_1277;
                temp_1311 = temp_915 * (1.0 / max(fma(fma(temp_915 * temp_915, temp_1297, (-(temp_1297))), temp_1297, 1.0), 9.99999997E-07)) * (temp_915 * (1.0 / max(fma(fma(temp_915 * temp_915, temp_1297, (-(temp_1297))), temp_1297, 1.0), 9.99999997E-07))) * 0.318309873 * max(0.0, 1.0 / fma(temp_1306, temp_1279, temp_1305) * (1.0 / fma(temp_1306, temp_1278, temp_1305)) * 0.25) * temp_1279;
                temp_1312 = temp_1275 * 0.318309873;
                temp_1313 = temp_1307 * temp_1281;
                temp_1314 = temp_1282 * temp_1313;
                temp_1315 = fma(temp_1308, (-(temp_913)) + temp_923, temp_913) * temp_1311 * (temp_1299 * temp_1313);
                temp_1303 = floatBitsToInt(temp_1315);
                temp_1032 = floatBitsToInt(temp_1312);
                temp_1033 = fma(temp_921 * temp_1309 * (temp_1299 * temp_1310), temp_1312, temp_995);
                temp_1034 = fma(temp_922 * temp_1309 * (temp_1282 * temp_1310), temp_1312, temp_997);
                temp_1035 = fma(temp_914 * temp_1309 * (temp_1300 * temp_1310), temp_1312, temp_998);
                temp_1036 = fma(temp_1315, temp_1275, temp_999);
                temp_1037 = fma(fma(temp_1308, (-(temp_917)) + temp_923, temp_917) * temp_1311 * temp_1314, temp_1275, temp_1000);
                temp_1038 = fma(fma(temp_1308, (-(temp_918)) + temp_923, temp_918) * temp_1311 * (temp_1300 * temp_1313), temp_1275, temp_1001);
                temp_1304 = floatBitsToInt(temp_1314);
            }
            temp_1316 = temp_1303;
            temp_1317 = temp_1032;
            temp_1318 = temp_1033;
            temp_1319 = temp_1034;
            temp_1320 = temp_1035;
            temp_1321 = temp_1036;
            temp_1322 = temp_1037;
            temp_1323 = temp_1038;
            temp_1324 = temp_1304;
            temp_1325 = temp_969 + 1;
            temp_937 = temp_1325;
            temp_926 = intBitsToFloat(temp_1316);
            temp_927 = temp_1317;
            temp_961 = temp_1318;
            temp_963 = temp_1319;
            temp_964 = temp_1320;
            temp_965 = temp_1321;
            temp_966 = temp_1322;
            temp_967 = temp_1323;
            temp_928 = temp_1324;
            temp_929 = intBitsToFloat(temp_1316);
            temp_931 = temp_1318;
            temp_932 = temp_1319;
            temp_933 = temp_1320;
            temp_934 = temp_1321;
            temp_935 = temp_1323;
            temp_936 = temp_1322;
            if (temp_1325 >= temp_925)
            {
                temp_1326 = true;
                if (temp_1326)
                {
                    break;
                }
            }
        }
        while (true);
        temp_1326 = false;
    }
    temp_1327 = temp_930;
    temp_1328 = temp_929;
    temp_1329 = temp_931;
    temp_1330 = temp_932;
    temp_1331 = temp_933;
    temp_1332 = temp_934;
    temp_1333 = temp_935;
    temp_1334 = temp_936;
    temp_1335 = log2(fp_c6.data[95].x);
    temp_1336 = sqrt(temp_507) * temp_526;
    temp_1337 = temp_524 * temp_487;
    temp_1338 = temp_525 * temp_486;
    temp_1339 = temp_526 * temp_488;
    temp_1340 = gl_FragCoord.y;
    temp_1341 = temp_1339 + (temp_1338 + temp_1337) + (temp_1339 + (temp_1338 + temp_1337));
    temp_1342 = 1.0 / fp_c6.data[95].z;
    temp_1343 = fma(temp_487, (-(temp_1341)), temp_524);
    temp_1344 = fma(temp_486, (-(temp_1341)), temp_525);
    temp_1345 = fma(temp_488, (-(temp_1341)), temp_526);
    temp_1346 = 1.0 / (((-(temp_1335)) + log2(fp_c6.data[95].y)) * 0.693147182);
    temp_1347 = gl_FragCoord.x * fp_c3.data[18].z;
    temp_1348 = fma(temp_1345, fp_c3.data[12].z, fma(temp_1344, fp_c3.data[12].x, temp_1343 * fp_c3.data[12].y));
    temp_1349 = fma(temp_1345, fp_c3.data[11].z, fma(temp_1344, fp_c3.data[11].x, temp_1343 * fp_c3.data[11].y));
    temp_1350 = fma(temp_1345, fp_c3.data[13].z, fma(temp_1344, fp_c3.data[13].x, temp_1343 * fp_c3.data[13].y));
    temp_1351 = temp_1340 * fp_c3.data[18].w;
    temp_1352 = 1.0 / max(abs(temp_317), max(abs(temp_312), abs(temp_314)));
    temp_1353 = 1.0 / max(abs(temp_1350), max(abs(temp_1349), abs(temp_1348)));
    temp_1354 = texture(fp_t_tcb_26, vec3(temp_1347 * fp_c6.data[96].x, temp_1351 * fp_c6.data[96].y, exp2(log2(abs(((-(temp_1335)) + log2(min(max((-(temp_1336)), fp_c6.data[95].x), fp_c6.data[95].y))) * 0.693147182 * temp_1346)) * temp_1342) * fp_c6.data[96].z)).x;
    temp_1355 = textureLod(fp_t_tcb_34, vec3(temp_312 * temp_1352, temp_314 * temp_1352, temp_317 * (-(temp_1352))), fp_c6.data[97].x).xyzw;
    temp_1356 = textureLod(fp_t_tcb_34, vec3(temp_1349 * temp_1353, temp_1348 * temp_1353, temp_1350 * (-(temp_1353))), temp_483 * fp_c6.data[97].x).xyzw;
    temp_1357 = clamp(fma(sqrt(temp_507), 0.0199999996, -2.0), 0.0, 1.0);
    temp_1358 = (-(temp_1357)) > -1.0;
    temp_1359 = temp_1340;
    temp_1360 = temp_1328;
    if (!temp_1358)
    {
        temp_330 = 0.0;
        temp_1359 = 0.0;
        temp_1360 = 0.0;
    }
    temp_1361 = temp_330;
    temp_1362 = temp_1359;
    temp_1363 = temp_1360;
    temp_1364 = temp_1361;
    temp_1365 = temp_1362;
    temp_1366 = temp_1363;
    if (!(!temp_1358))
    {
        temp_1367 = fma(temp_441, fp_c3.data[1].z, fma(temp_442, fp_c3.data[1].x, temp_440 * fp_c3.data[1].y));
        temp_1368 = fma(temp_441, fp_c3.data[0].z, fma(temp_442, fp_c3.data[0].x, temp_440 * fp_c3.data[0].y));
        temp_1369 = fma(temp_441, fp_c3.data[2].z, fma(temp_442, fp_c3.data[2].x, temp_440 * fp_c3.data[2].y));
        temp_1370 = (-(temp_524)) + temp_1367;
        temp_1371 = (-(temp_525)) + temp_1368;
        temp_1372 = (-(temp_526)) + temp_1369;
        temp_1373 = fma(temp_483, 0.5, 0.5) * fma(temp_483, 0.5, 0.5) * 0.5;
        temp_1374 = (-(temp_1357)) + 1.0;
        temp_1375 = inversesqrt(fma(temp_1372, temp_1372, fma(temp_1371, temp_1371, temp_1370 * temp_1370)));
        temp_1376 = (-(temp_1373)) + 1.0;
        temp_1377 = max(clamp(temp_915 * (1.0 / (min(max(temp_444, 9.99999997E-07), 1.0) * min(max(temp_444, 9.99999997E-07), 1.0))), 0.0, 1.0), 0.00499999989);
        temp_1378 = temp_1370 * temp_1375;
        temp_1379 = temp_1371 * temp_1375;
        temp_1380 = temp_1372 * temp_1375;
        temp_1381 = clamp(fma(temp_488, temp_1380, fma(temp_486, temp_1379, temp_487 * temp_1378)), 0.0, 1.0);
        temp_1382 = clamp(fma(temp_488, temp_1369, fma(temp_486, temp_1368, temp_487 * temp_1367)), 0.0, 1.0);
        temp_1383 = clamp(fma(temp_1369, temp_1380, fma(temp_1368, temp_1379, temp_1367 * temp_1378)), 0.0, 1.0);
        temp_1384 = exp2(temp_1383 * fma(temp_1383, -5.55472994, -6.98316002));
        temp_1385 = temp_1382 * (temp_1377 * (1.0 / max(fma(temp_1381, fma(temp_1381, temp_1377 * temp_1377, (-(temp_1381))), 1.0), 9.99999997E-07)) * (temp_1377 * (1.0 / max(fma(temp_1381, fma(temp_1381, temp_1377 * temp_1377, (-(temp_1381))), 1.0), 9.99999997E-07))) * 0.318309873 * max(0.0, 1.0 / fma(temp_1376, temp_1382, temp_1373) * (1.0 / fma(temp_1376, clamp((-(temp_1339)) + ((-(temp_1338)) + (-(temp_1337))), 0.0, 1.0), temp_1373)) * 0.25));
        temp_1364 = temp_1374 * (max(0.0, fma(temp_316, temp_469, fma(temp_315, temp_454, fma(temp_300, 0.282094806, temp_313 * temp_448)))) * 3.14159274 * (fma((-(temp_913)) + temp_923, temp_1384, temp_913) * temp_1385));
        temp_1365 = temp_1374 * (max(0.0, fma(temp_321, temp_469, fma(temp_333, temp_454, fma(temp_309, 0.282094806, temp_310 * temp_448)))) * 3.14159274 * (fma((-(temp_918)) + temp_923, temp_1384, temp_918) * temp_1385));
        temp_1366 = temp_1374 * (max(0.0, fma(temp_347, temp_469, fma(temp_334, temp_454, fma(temp_325, 0.282094806, temp_342 * temp_448)))) * 3.14159274 * (fma((-(temp_917)) + temp_923, temp_1384, temp_917) * temp_1385));
    }
    temp_1386 = temp_1364;
    temp_1387 = temp_1365;
    temp_1388 = temp_1366;
    temp_1389 = ((-(temp_483)) + 1.0) * ((-(temp_483)) + 1.0) * (((-(temp_483)) + 1.0) * ((-(temp_483)) + 1.0));
    temp_1390 = clamp(0.0 + min(temp_1389 * fma(temp_1389, 1.89499998, -0.168799996), fma(temp_924, fma(temp_924, fma(temp_924, -5.06899977, 8.40400028), -4.85300016), 0.9903)), 0.0, 1.0);
    temp_1391 = fma(temp_314, 0.5, 0.5);
    temp_1392 = temp_920 * temp_1327 * fp_c6.data[68].x;
    temp_1393 = (-(temp_1390)) + clamp(fma(temp_924, fma(temp_924, 0.193900004, fma(temp_1389, 1.40400004, -0.522800028)), fma(temp_1389, fma(temp_1389, fma(temp_1389, 2.66100001, -3.60299993), 1.699), 0.604499996)), 0.0, 1.0);
    temp_1394 = temp_923 * temp_1390;
    temp_1395 = temp_919 * temp_1327 * fp_c6.data[68].x;
    temp_1396 = exp2(log2(abs(temp_1355.w)) * fp_c3.data[64].y) * fp_c3.data[64].x;
    temp_1397 = fma(fp_c6.data[94].z, fp_c3.data[1].z, fma(fp_c6.data[94].x, fp_c3.data[1].x, fp_c6.data[94].y * fp_c3.data[1].y));
    temp_1398 = fma(min(fma(temp_379, 0.032271646, fma(temp_377, 0.0843181387, temp_380 * 0.165476814)) * (1.0 / uintBitsToFloat(fp_s1.data[35])), 1.0) + -1.0, fp_c6.data[68].x, 1.0);
    temp_1399 = fma(fp_c6.data[94].z, fp_c3.data[0].z, fma(fp_c6.data[94].x, fp_c3.data[0].x, fp_c6.data[94].y * fp_c3.data[0].y));
    temp_1400 = fma(fp_c6.data[94].z, fp_c3.data[2].z, fma(fp_c6.data[94].x, fp_c3.data[2].x, fp_c6.data[94].y * fp_c3.data[2].y));
    temp_1401 = temp_919 * (((-(fp_c6.data[68].x)) + 1.0) * fp_c7.data[2].x);
    temp_1402 = exp2(log2(abs(temp_1356.w)) * fp_c3.data[64].y) * fp_c3.data[64].x;
    temp_1403 = temp_919 * fp_c7.data[2].y;
    temp_1404 = temp_1398 * temp_1403;
    temp_1405 = clamp((temp_1354 + max(0.0, (-(temp_1336)) + (-(fp_c6.data[95].y)))) * (1.0 / (-(temp_1336))), 0.0, 1.0);
    if (!(0.0 != fp_c6.data[101].z))
    {
        temp_1406 = log2(abs((-(clamp(fma(sqrt(temp_507), fp_c6.data[100].x, (-(fp_c6.data[100].y))), 0.0, 1.0))) + 1.0));
        temp_1407 = clamp(fma(fma(temp_526, temp_1400, fma(temp_525, temp_1399, temp_524 * temp_1397)), -0.5, 0.5), 0.0, 1.0);
        temp_1408 = texture(fp_t_tcb_36, vec2(fma(sqrt((-(temp_1407)) + 1.0) * 0.636619747, (-(fma(temp_1407, fma(temp_1407, fma(temp_1407, -0.0187292993, 0.0742609948), -0.212114394), 1.57072878))), 1.0), fma(fma(exp2(temp_1406 * fp_c6.data[102].y), (-(fp_c6.data[102].w)) + 1.0, fp_c6.data[102].w), 0.5, 0.5))).xyz;
        temp_1409 = clamp(((-(exp2(temp_1406 * fp_c6.data[102].x))) + 1.0) * fp_c6.data[102].z, 0.0, 1.0);
        temp_1410 = clamp(((-(exp2(log2(abs((-(clamp(fma(sqrt(temp_507), fp_c6.data[101].x, (-(fp_c6.data[101].y))), 0.0, 1.0))) + 1.0)) * fp_c6.data[103].x))) + 1.0) * fma((-(exp2(log2(abs(clamp(0.0 + (-(temp_524)), 0.0, 1.0))) * fp_c6.data[103].z))), fp_c6.data[103].w, 1.0) * fp_c6.data[104].w, 0.0, 1.0);
        temp_1411 = (-(temp_1410)) + 1.0;
        temp_1412 = temp_1409 * temp_1411;
        temp_1413 = fma(temp_1408.x, temp_1412, temp_1410 * fp_c6.data[104].x);
        temp_1414 = fma(temp_1408.y, temp_1412, temp_1410 * fp_c6.data[104].y);
        temp_1415 = fma(temp_1408.z, temp_1412, temp_1410 * fp_c6.data[104].z);
        temp_1416 = temp_1405 * fma((-((-(temp_1409)) + 1.0)), temp_1411, 1.0);
    }
    else
    {
        temp_1417 = fma((-(temp_1397)) + (-(fp_c3.data[1].y)), fp_c6.data[100].z, temp_1397);
        temp_1418 = fma((-(temp_1399)) + (-(fp_c3.data[0].y)), fp_c6.data[100].z, temp_1399);
        temp_1419 = fma((-(temp_1400)) + (-(fp_c3.data[2].y)), fp_c6.data[100].z, temp_1400);
        temp_1420 = inversesqrt(fma(temp_1419, temp_1419, fma(temp_1418, temp_1418, temp_1417 * temp_1417)));
        temp_1421 = fma(temp_526, temp_1419 * temp_1420, fma(temp_525, temp_1418 * temp_1420, temp_524 * (temp_1417 * temp_1420)));
        temp_1422 = clamp(fma(temp_1421, -0.5, 0.5), 0.0, 1.0);
        temp_1423 = texture(fp_t_tcb_36, vec2(fma(sqrt((-(temp_1422)) + 1.0) * 0.636619747, (-(fma(temp_1422, fma(temp_1422, fma(temp_1422, -0.0187292993, 0.0742609948), -0.212114394), 1.57072878))), 1.0), fma(exp2(log2(abs(fma(clamp(0.0 + temp_528, 0.0, 1.0), 0.5, 0.5))) * fp_c6.data[102].y), 0.5, 0.5))).xyz;
        temp_1424 = 1.0 / fp_c6.data[100].x;
        temp_1425 = (1.0 + fp_c6.data[100].y) * temp_1424;
        temp_1426 = temp_1425 * exp2(exp2(log2(abs(1.0 / max(fp_c6.data[102].x, 0.100000001) * 30.0)) * 0.5) * log2(abs(max(0.0, fma((-(temp_1424)), fp_c6.data[100].y, sqrt(temp_507))) * (1.0 / temp_1425)))) * fma(fma(temp_1421, 0.5, 0.5), -1.0 + fp_c6.data[100].w, 1.0) * (fp_c6.data[102].z * 1.17647052);
        temp_1427 = exp2(temp_1426 * -0.000216404267);
        temp_1428 = temp_1405 * clamp(((-(exp2(log2(abs((-(clamp(fma(sqrt(temp_507), fp_c6.data[101].x, (-(fp_c6.data[101].y))), 0.0, 1.0))) + 1.0)) * fp_c6.data[103].x))) + 1.0) * fma((-(exp2(log2(abs(clamp(0.0 + (-(temp_524)), 0.0, 1.0))) * fp_c6.data[103].z))), fp_c6.data[103].w, 1.0) * fp_c6.data[104].w, 0.0, 1.0);
        temp_1429 = ((-(exp2(temp_1405 * (temp_1426 * -0.000150000007) * 1.44269502))) + 1.0) * 1.33333325;
        temp_1430 = 1.0 / min(max((-(temp_1427)) + 1.0, 9.99999975E-05), 1.0);
        temp_1431 = temp_1430 * temp_1429;
        temp_1432 = temp_1423.y * temp_1431;
        temp_1433 = temp_1423.x * temp_1431;
        temp_1434 = temp_1423.z * temp_1429 * temp_1430;
        temp_1435 = fma(temp_1428, (-(temp_1432)) + fp_c6.data[104].y, temp_1432);
        temp_1436 = fma(temp_1428, (-(temp_1433)) + fp_c6.data[104].x, temp_1433);
        temp_1437 = (-(temp_1434)) + fp_c6.data[104].z;
        temp_1438 = fma(temp_1428, temp_1437, temp_1434);
        temp_1439 = fma(temp_1436, 0.298911989, temp_1435 * 0.586610973);
        temp_1440 = fma(temp_1438, 0.114478, temp_1439);
        temp_1441 = temp_1440 > 5.0;
        temp_1442 = temp_1439;
        temp_1443 = temp_1428;
        temp_1444 = temp_1437;
        temp_1416 = fma((-(temp_1427)), (-(temp_1428)) + 1.0, 1.0);
        if (!temp_1441)
        {
            temp_1442 = temp_1438;
            temp_1443 = temp_1436;
            temp_1444 = temp_1435;
        }
        temp_1445 = temp_1442;
        temp_1446 = temp_1443;
        temp_1447 = temp_1444;
        temp_1448 = temp_1445;
        temp_1449 = temp_1446;
        temp_1450 = temp_1447;
        temp_1451 = temp_1445;
        if (!(!temp_1441))
        {
            temp_1452 = temp_1440 + -5.0;
            temp_1453 = abs(temp_1452) > 1.0;
            if (!temp_1453)
            {
                temp_1448 = -0.0 + abs(temp_1452);
            }
            temp_1454 = temp_1448;
            temp_1455 = temp_1454;
            temp_1456 = temp_1454;
            if (temp_1453)
            {
                temp_1455 = 1.0 / abs(temp_1452);
            }
            temp_1457 = temp_1455;
            if (temp_1453)
            {
                temp_1456 = temp_1457;
            }
            temp_1458 = temp_1456;
            temp_1459 = temp_1458 * temp_1458;
            temp_1460 = fma(temp_1459 * fma(temp_1459, fma(temp_1459, -0.823362947, -5.67486715), -6.5655551) * temp_1458, 1.0 / fma(temp_1459, fma(temp_1459, temp_1459 + 11.3353882, 28.8424683), 19.6966705), temp_1458);
            temp_1461 = floatBitsToInt(temp_1460);
            if (temp_1453)
            {
                temp_1461 = floatBitsToInt((-(temp_1460)) + 1.57079637);
            }
            temp_1462 = temp_1461;
            temp_1463 = intBitsToFloat(temp_1462);
            if (!(!(abs(temp_1452) <= intBitsToFloat(0x7F800000))))
            {
                temp_1463 = intBitsToFloat(floatBitsToInt(temp_1452) & 0x80000000 | temp_1462);
            }
            temp_1464 = temp_1463;
            temp_1465 = (temp_1464 + 5.0) * (1.0 / temp_1440);
            temp_1449 = temp_1436 * temp_1465;
            temp_1450 = temp_1435 * temp_1465;
            temp_1451 = temp_1438 * temp_1465;
        }
        temp_1466 = temp_1449;
        temp_1467 = temp_1450;
        temp_1468 = temp_1451;
        temp_1413 = temp_1466;
        temp_1414 = temp_1467;
        temp_1415 = temp_1468;
    }
    temp_1469 = temp_1413;
    temp_1470 = temp_1414;
    temp_1471 = temp_1415;
    temp_1472 = temp_1416;
    if (temp_445)
    {
        temp_33 = min(temp_5, temp_6);
    }
    temp_1473 = temp_33;
    temp_1474 = fma(fma(temp_913, temp_1393, temp_1394) * (temp_1356.x * temp_1402), temp_1404, temp_1386 * temp_1395) + (fma(temp_921 * (temp_1355.x * temp_1396), temp_1401, temp_921 * fma(fma(temp_446, temp_388 + (-(temp_470)), temp_470), temp_1392, fma(temp_1391, (-(fp_c6.data[74].x)) + fp_c6.data[73].x, fp_c6.data[74].x))) + temp_1329 + temp_1332);
    temp_1475 = fma(fma(temp_918, temp_1393, temp_1394) * (temp_1356.y * temp_1402), temp_1404, temp_1387 * temp_1395) + (fma(temp_914 * (temp_1355.y * temp_1396), temp_1401, temp_914 * fma(fma(clamp((temp_385 + (-(temp_392))) * (1.0 / temp_395), 0.0, 1.0), temp_385 + (-(temp_475)), temp_475), temp_1392, fma(temp_1391, (-(fp_c6.data[74].y)) + fp_c6.data[73].y, fp_c6.data[74].y))) + temp_1331 + temp_1333);
    temp_1476 = fma(fma(temp_917, temp_1393, temp_1394) * (temp_1356.z * temp_1402) * temp_1403, temp_1398, temp_1388 * temp_1395) + (fma(temp_922 * (temp_1355.z * temp_1396), temp_1401, temp_922 * fma(fma(clamp((temp_383 + (-(temp_390))) * (1.0 / temp_396), 0.0, 1.0), temp_383 + (-(temp_477)), temp_477), temp_1392, fma(temp_1391, (-(fp_c6.data[74].z)) + fp_c6.data[73].z, fp_c6.data[74].z))) + temp_1330 + temp_1334);
    temp_1477 = fma((-(temp_1474)) + temp_1469, temp_1472, temp_1474);
    temp_1478 = fma((-(temp_1475)) + temp_1470, temp_1472, temp_1475);
    temp_1479 = clamp(0.0 + temp_1347, 0.0, 1.0);
    temp_1480 = fma((-(temp_1476)) + temp_1471, temp_1472, temp_1476);
    temp_1481 = clamp(0.0 + temp_1351, 0.0, 1.0);
    temp_1482 = fma(fp_c4.data[4].z, fp_c3.data[2].z, fma(fp_c4.data[4].x, fp_c3.data[2].x, fp_c4.data[4].y * fp_c3.data[2].y)) + fp_c3.data[2].w + fma(in_attr3.z, fp_c3.data[2].z, fma(in_attr3.x, fp_c3.data[2].x, in_attr3.y * fp_c3.data[2].y));
    if (!(!(temp_1473 >= (-(temp_1482)))))
    {
        temp_1483 = temp_1479 * fp_c6.data[96].x;
        temp_1484 = temp_1481 * fp_c6.data[96].y;
        temp_1485 = exp2(log2(abs(((-(temp_1335)) + log2(min(max((-(temp_1482)), fp_c6.data[95].x), fp_c6.data[95].y))) * 0.693147182 * temp_1346)) * temp_1342) * fp_c6.data[96].z;
        temp_1486 = texture(fp_t_tcb_24, vec3(temp_1483, temp_1484, temp_1485)).xyz;
        temp_1487 = texture(fp_t_tcb_22, vec3(temp_1483, temp_1484, temp_1485)).xyz;
        temp_1488 = clamp(temp_1482 * (-(1.0 / fp_c6.data[95].x)), 0.0, 1.0);
        temp_1489 = fma(temp_1477, exp2((-(temp_1486.x * temp_1488))), temp_1487.x * temp_1488);
        temp_1490 = fma(temp_1478, exp2((-(temp_1486.y * temp_1488))), temp_1487.y * temp_1488);
        temp_1491 = floatBitsToInt(fma(temp_1480, exp2((-(temp_1486.z * temp_1488))), temp_1487.z * temp_1488));
    }
    else
    {
        temp_1492 = temp_1346 * 0.693147182;
        temp_1493 = temp_1479 * fp_c6.data[96].x;
        temp_1494 = temp_1481 * fp_c6.data[96].y;
        temp_1495 = exp2(temp_1342 * log2(abs(((-(temp_1335)) + log2(min(max((-(temp_1482)), fp_c6.data[95].x), fp_c6.data[95].y))) * temp_1492))) * fp_c6.data[96].z;
        temp_1496 = texture(fp_t_tcb_24, vec3(temp_1493, temp_1494, temp_1495)).xyz;
        temp_1497 = exp2(log2(abs(((-(temp_1335)) + log2(min(max(temp_1473, fp_c6.data[95].x), fp_c6.data[95].y))) * temp_1492)) * temp_1342) * fp_c6.data[96].z;
        temp_1498 = texture(fp_t_tcb_24, vec3(temp_1493, temp_1494, temp_1497)).xyz;
        temp_1499 = texture(fp_t_tcb_22, vec3(temp_1493, temp_1494, temp_1497)).xyz;
        temp_1500 = texture(fp_t_tcb_22, vec3(temp_1493, temp_1494, temp_1495)).xyz;
        temp_1501 = 1.0 / fp_c6.data[95].x;
        temp_1502 = clamp(temp_1482 * (-(temp_1501)), 0.0, 1.0);
        temp_1503 = clamp(temp_1473 * temp_1501, 0.0, 1.0);
        temp_1489 = fma(temp_1477, exp2(fma(temp_1498.x, temp_1503, (-(temp_1502 * temp_1496.x)))), fma(temp_1502, temp_1500.x, (-(temp_1499.x * temp_1503))));
        temp_1490 = fma(temp_1478, exp2(fma(temp_1498.y, temp_1503, (-(temp_1502 * temp_1496.y)))), fma(temp_1502, temp_1500.y, (-(temp_1499.y * temp_1503))));
        temp_1491 = floatBitsToInt(fma(temp_1480, exp2(fma(temp_1498.z, temp_1503, (-(temp_1502 * temp_1496.z)))), fma(temp_1502, temp_1500.z, (-(temp_1499.z * temp_1503)))));
    }
    temp_1504 = temp_1489;
    temp_1505 = temp_1490;
    temp_1506 = temp_1491;
    temp_1507 = floatBitsToInt(temp_1504);
    temp_1508 = floatBitsToInt(temp_1505);
    if (temp_25)
    {
        temp_1507 = floatBitsToInt(temp_1504 + fp_c6.data[68].z);
        temp_1508 = floatBitsToInt(temp_1505 + fp_c6.data[68].z);
    }
    temp_1509 = temp_1507;
    temp_1510 = temp_1508;
    out_attr0.x = intBitsToFloat(temp_1509);
    out_attr0.y = intBitsToFloat(temp_1510);
    out_attr0.z = intBitsToFloat(temp_1506);
    out_attr0.w = temp_191.w * (fp_c5.data[26].w * fp_c4.data[6].x);
    return;
}
