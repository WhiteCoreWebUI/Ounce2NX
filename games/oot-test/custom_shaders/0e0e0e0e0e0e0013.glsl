// Replacement for 9aa7f545bb5abcae (ApplicationPackage, SHAB@0x1e5000+0x1a2678),
// the full-screen pass that resolves the grass shadow map into the screen's
// shadow term (its fourth output, which the grass colour shaders 1019c4564aa0d265
// and 96dbc0392691b437 read as their ambient and sun terms near the camera).
// Near the camera the game filters the map with up to 11 gathers turned by
// interleaved gradient noise (tcb_E); from c4[64].x out it compares a single
// texel of the map (tcb_10), 0 or 1, with nothing between. The game's neural
// upscaler hides both with its jitter over frames; the runtime's stand-in
// does not accumulate, so that compare showed as stair steps and bands.
// Here the far compare takes the map's four nearest texels with bilinear
// weights (one gather in place of one fetch). Nothing else changes.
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

layout (binding = 1, std140) uniform _fp_c3
{
    precise vec4 data[4096];
} fp_c3;

layout (binding = 2, std140) uniform _fp_c4
{
    precise vec4 data[4096];
} fp_c4;

layout (binding = 3, std140) uniform _fp_c5
{
    precise vec4 data[4096];
} fp_c5;

layout (binding = 0) uniform sampler2D fp_t_tcb_8;
layout (binding = 1) uniform sampler2DArrayShadow fp_t_tcb_C;
layout (binding = 2) uniform sampler2DShadow fp_t_tcb_E;
layout (binding = 3) uniform sampler2D fp_t_tcb_A;
layout (binding = 4) uniform sampler2D fp_t_tcb_12;
layout (binding = 5) uniform sampler2D fp_t_tcb_10;
layout (location = 0) noperspective in vec4 in_attr0;
layout (location = 1) noperspective in vec4 in_attr1;

layout (location = 0) out vec4 out_attr0;


void main()
{
    precise float temp_0;
    precise float temp_1;
    precise float temp_2;
    bool temp_3;
    precise float temp_4;
    precise vec3 temp_5;
    precise float temp_6;
    precise float temp_7;
    precise float temp_8;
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
    bool temp_51;
    int temp_52;
    int temp_53;
    int temp_54;
    int temp_55;
    int temp_56;
    int temp_57;
    int temp_58;
    bool temp_59;
    bool temp_60;
    bool temp_61;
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
    uint temp_101;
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
    bool temp_129;
    int temp_130;
    precise float temp_131;
    int temp_132;
    int temp_133;
    precise float temp_134;
    precise float temp_135;
    precise float temp_136;
    int temp_137;
    int temp_138;
    bool temp_139;
    bool temp_140;
    bool temp_141;
    bool temp_142;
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
    int temp_159;
    precise float temp_160;
    bool temp_161;
    precise float temp_162;
    precise float temp_163;
    int temp_164;
    bool temp_165;
    bool temp_166;
    uint temp_167;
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
    precise vec4 temp_212;
    precise vec4 temp_213;
    precise vec4 temp_214;
    precise float temp_215;
    precise float temp_216;
    precise float temp_217;
    precise float temp_218;
    precise float temp_219;
    precise float temp_220;
    precise float temp_221;
    bool temp_222;
    precise float temp_223;
    precise float temp_224;
    precise vec4 temp_225;
    precise vec4 temp_226;
    precise float temp_227;
    precise float temp_228;
    bool temp_229;
    precise float temp_230;
    precise float temp_231;
    precise float temp_232;
    precise float temp_233;
    precise float temp_234;
    precise vec4 temp_235;
    precise vec4 temp_236;
    precise vec4 temp_237;
    precise vec4 temp_238;
    precise float temp_239;
    precise vec4 temp_240;
    precise float temp_241;
    precise float temp_242;
    precise float temp_243;
    precise float temp_244;
    precise float temp_245;
    precise float temp_246;
    precise float temp_247;
    precise float temp_248;
    bool temp_249;
    precise float temp_250;
    precise float temp_251;
    precise float temp_252;
    precise float temp_253;
    precise float temp_254;
    precise float temp_255;
    precise float temp_256;
    precise float temp_257;
    precise float temp_258;
    temp_0 = in_attr1.x;
    temp_1 = in_attr1.y;
    temp_2 = texture(fp_t_tcb_8, vec2(temp_0, temp_1)).x;
    temp_3 = temp_2 >= 1.0;
    temp_4 = temp_1;
    if (temp_3)
    {
        discard;
    }
    temp_5 = textureGather(fp_t_tcb_8, vec2(fma(0.25, fp_c3.data[18].z, temp_0), fma(0.25, fp_c3.data[18].w, temp_1)), 0).xzw;
    if (temp_3)
    {
        out_attr0.x = intBitsToFloat(undef);
        out_attr0.y = intBitsToFloat(undef);
        out_attr0.z = intBitsToFloat(undef);
        out_attr0.w = intBitsToFloat(undef);
        return;
    }
    temp_6 = fma(fp_c3.data[7].z, 0.5, temp_0 + -0.5);
    temp_7 = fma(fp_c3.data[8].z, -0.5, temp_1 + -0.5);
    temp_8 = fp_c3.data[17].x * -2.0;
    temp_9 = fp_c3.data[17].y * 2.0;
    temp_10 = temp_8 * temp_6;
    temp_11 = fma(temp_5.z, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_12 = temp_9 * temp_7;
    temp_13 = fma(temp_5.y, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_14 = temp_10 * (-(temp_11));
    temp_15 = fma(temp_5.x, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_16 = temp_12 * (-(temp_11));
    temp_17 = fma(temp_8 * (temp_6 + fp_c3.data[18].z), (-(temp_13)), (-(temp_14)));
    temp_18 = fma(temp_8 * (temp_6 + (-(fp_c3.data[18].z))), (-(temp_15)), (-(temp_14)));
    temp_19 = fma(temp_10, (-(temp_15)), (-(temp_14)));
    temp_20 = temp_11 + (-(temp_13));
    temp_21 = fma(temp_10, (-(temp_13)), (-(temp_14)));
    temp_22 = fma(temp_12, (-(temp_13)), (-(temp_16)));
    temp_23 = fma(temp_12, (-(temp_15)), (-(temp_16)));
    temp_24 = fma(temp_9 * (temp_7 + (-(fp_c3.data[18].w))), (-(temp_13)), (-(temp_16)));
    temp_25 = temp_11 + (-(temp_15));
    temp_26 = fma(temp_9 * (temp_7 + fp_c3.data[18].w), (-(temp_15)), (-(temp_16)));
    temp_27 = fma(temp_20, temp_21, (-(temp_17 * temp_20)));
    temp_28 = fma(temp_17, temp_24, (-(temp_22 * temp_21)));
    temp_29 = fma(temp_26, temp_18, (-(temp_19 * temp_23)));
    temp_30 = fma(temp_22, temp_20, (-(temp_20 * temp_24)));
    temp_31 = fma(temp_19, temp_25, (-(temp_25 * temp_18)));
    temp_32 = fma(temp_25, temp_23, (-(temp_26 * temp_25)));
    temp_33 = fma(temp_17, temp_25, (-(temp_20 * temp_19)));
    temp_34 = fma(temp_20, temp_26, (-(temp_22 * temp_25)));
    temp_35 = fma(temp_22, temp_19, (-(temp_17 * temp_26)));
    temp_36 = inversesqrt(fma(temp_28, temp_28, fma(temp_30, temp_30, temp_27 * temp_27)));
    temp_37 = inversesqrt(fma(temp_29, temp_29, fma(temp_32, temp_32, temp_31 * temp_31)));
    temp_38 = inversesqrt(fma(temp_35, temp_35, fma(temp_34, temp_34, temp_33 * temp_33)));
    temp_39 = fma(temp_33, temp_38, fma(temp_31, temp_37, temp_27 * temp_36)) * 0.333333343;
    temp_40 = fma(temp_34, temp_38, fma(temp_32, temp_37, temp_30 * temp_36)) * 0.333333343;
    temp_41 = max(temp_29 * temp_37, max(temp_28 * temp_36, temp_35 * temp_38));
    temp_42 = inversesqrt(fma(temp_41, temp_41, fma(temp_40, temp_40, temp_39 * temp_39)));
    temp_43 = temp_39 * temp_42;
    temp_44 = temp_40 * temp_42;
    temp_45 = temp_41 * temp_42;
    temp_46 = fma(temp_45, fp_c3.data[11].z, fma(temp_44, fp_c3.data[11].x, temp_43 * fp_c3.data[11].y));
    temp_47 = fma(temp_2, fp_c3.data[16].x, fp_c3.data[14].x);
    temp_48 = fma(temp_45, fp_c3.data[12].z, fma(temp_44, fp_c3.data[12].x, temp_43 * fp_c3.data[12].y));
    temp_49 = fma(temp_45, fp_c3.data[13].z, fma(temp_44, fp_c3.data[13].x, temp_43 * fp_c3.data[13].y));
    temp_50 = temp_47 * (-(in_attr0.y));
    temp_51 = temp_47 > fp_c3.data[0x315].y;
    temp_52 = 2;
    if (!temp_51)
    {
        temp_52 = 1;
    }
    temp_53 = temp_52;
    temp_54 = temp_53;
    if (!(temp_47 > fp_c3.data[0x315].x))
    {
        temp_54 = !temp_51 ? 0 : 1;
    }
    temp_55 = temp_54;
    temp_56 = temp_55 + 1;
    if (!(temp_47 > fp_c3.data[0x315].z))
    {
        temp_56 = temp_55;
    }
    temp_57 = temp_56;
    temp_58 = min(temp_57, 2) << 4;
    temp_59 = temp_58 == 0;
    temp_60 = temp_58 == 16;
    temp_61 = temp_58 == 32;
    temp_62 = temp_47 * (-(in_attr0.x));
    temp_63 = fma(temp_47, fp_c4.data[66].z, 1.0) * fma(exp2(log2(abs(clamp(fma((-(temp_49)), fp_c4.data[23].z, fma((-(temp_48)), fp_c4.data[23].y, (-(temp_46 * fp_c4.data[23].x)))), 0.0, 1.0))) * fp_c4.data[112].z), (-(fp_c4.data[112].x)) + fp_c4.data[112].y, fp_c4.data[112].x);
    temp_64 = fma(temp_44, temp_63, temp_62);
    temp_65 = fma(temp_46, temp_63, fma((-(temp_47)), fp_c3.data[11].z, fma(temp_62, fp_c3.data[11].x, temp_50 * fp_c3.data[11].y)) + fp_c3.data[11].w);
    temp_66 = fma(temp_49, temp_63, fma((-(temp_47)), fp_c3.data[13].z, fma(temp_62, fp_c3.data[13].x, temp_50 * fp_c3.data[13].y)) + fp_c3.data[13].w);
    temp_67 = fma(temp_43, temp_63, temp_50);
    temp_68 = fma(temp_45, temp_63, (-(temp_47)));
    temp_69 = fma(temp_48, temp_63, fma((-(temp_47)), fp_c3.data[12].z, fma(temp_62, fp_c3.data[12].x, temp_50 * fp_c3.data[12].y)) + fp_c3.data[12].w);
    temp_70 = fma(temp_65, fp_c3.data[0x317].x, temp_69 * fp_c3.data[0x317].y);
    temp_71 = fma(temp_65, fp_c3.data[0x318].x, temp_69 * fp_c3.data[0x318].y);
    temp_72 = fma(temp_65, fp_c3.data[0x31A].x, temp_69 * fp_c3.data[0x31A].y);
    temp_73 = fma(temp_68, fp_c3.data[0x307].z, fma(temp_64, fp_c3.data[0x307].x, temp_67 * fp_c3.data[0x307].y)) + fp_c3.data[0x307].w;
    temp_74 = fma(temp_68, fp_c3.data[0x30B].z, fma(temp_64, fp_c3.data[0x30B].x, temp_67 * fp_c3.data[0x30B].y)) + fp_c3.data[0x30B].w;
    temp_75 = fma(temp_68, fp_c3.data[0x30F].z, fma(temp_64, fp_c3.data[0x30F].x, temp_67 * fp_c3.data[0x30F].y)) + fp_c3.data[0x30F].w;
    temp_76 = temp_66;
    temp_77 = temp_71;
    temp_78 = temp_70;
    temp_79 = temp_72;
    temp_80 = temp_73;
    if (temp_59)
    {
        temp_76 = temp_73;
    }
    temp_81 = temp_76;
    temp_82 = temp_81;
    if (temp_60)
    {
        temp_82 = temp_74;
    }
    temp_83 = temp_82;
    temp_84 = fma(temp_68, fp_c3.data[0x304].z, fma(temp_64, fp_c3.data[0x304].x, temp_67 * fp_c3.data[0x304].y)) + fp_c3.data[0x304].w;
    temp_85 = fma(temp_68, fp_c3.data[0x305].z, fma(temp_64, fp_c3.data[0x305].x, temp_67 * fp_c3.data[0x305].y)) + fp_c3.data[0x305].w;
    temp_86 = temp_83;
    temp_87 = temp_84;
    temp_88 = temp_85;
    if (temp_61)
    {
        temp_86 = temp_75;
    }
    temp_89 = temp_86;
    temp_90 = fma(temp_68, fp_c3.data[0x308].z, fma(temp_64, fp_c3.data[0x308].x, temp_67 * fp_c3.data[0x308].y)) + fp_c3.data[0x308].w;
    temp_91 = fma(temp_68, fp_c3.data[0x306].z, fma(temp_64, fp_c3.data[0x306].x, temp_67 * fp_c3.data[0x306].y)) + fp_c3.data[0x306].w;
    temp_92 = fma(temp_68, fp_c3.data[0x309].z, fma(temp_64, fp_c3.data[0x309].x, temp_67 * fp_c3.data[0x309].y)) + fp_c3.data[0x309].w;
    temp_93 = 1.0 / temp_89;
    temp_94 = fma(temp_68, fp_c3.data[0x30C].z, fma(temp_64, fp_c3.data[0x30C].x, temp_67 * fp_c3.data[0x30C].y)) + fp_c3.data[0x30C].w;
    temp_95 = fma(temp_68, fp_c3.data[0x30A].z, fma(temp_64, fp_c3.data[0x30A].x, temp_67 * fp_c3.data[0x30A].y)) + fp_c3.data[0x30A].w;
    temp_96 = fma(temp_68, fp_c3.data[0x30D].z, fma(temp_64, fp_c3.data[0x30D].x, temp_67 * fp_c3.data[0x30D].y)) + fp_c3.data[0x30D].w;
    temp_97 = fma(temp_68, fp_c3.data[0x30E].z, fma(temp_64, fp_c3.data[0x30E].x, temp_67 * fp_c3.data[0x30E].y)) + fp_c3.data[0x30E].w;
    temp_98 = temp_91;
    if (temp_59)
    {
        temp_77 = temp_84;
    }
    temp_99 = temp_77;
    temp_100 = 0.5 * fp_c3.data[0x316].x;
    temp_101 = clamp(uint(max(roundEven(float(temp_57)), 0.0)), 0u, 0xFFFFu);
    temp_102 = temp_99;
    if (temp_59)
    {
        temp_78 = temp_85;
    }
    temp_103 = temp_78;
    temp_104 = 0.5 * (-(fp_c3.data[0x316].x));
    temp_105 = temp_103;
    if (temp_60)
    {
        temp_102 = temp_90;
    }
    temp_106 = temp_102;
    temp_107 = 0.5 * fp_c3.data[0x316].y;
    temp_108 = temp_106;
    if (temp_59)
    {
        temp_79 = temp_91;
    }
    temp_109 = temp_79;
    temp_110 = 0.5 * (-(fp_c3.data[0x316].y));
    temp_111 = temp_109;
    if (temp_60)
    {
        temp_105 = temp_92;
    }
    temp_112 = temp_105;
    temp_113 = temp_112;
    if (temp_61)
    {
        temp_108 = temp_94;
    }
    temp_114 = temp_108;
    if (temp_60)
    {
        temp_111 = temp_95;
    }
    temp_115 = temp_111;
    temp_116 = temp_115;
    if (temp_61)
    {
        temp_113 = temp_96;
    }
    temp_117 = temp_113;
    temp_118 = fma(temp_93, temp_114, temp_100);
    temp_119 = temp_118;
    if (temp_61)
    {
        temp_116 = temp_97;
    }
    temp_120 = temp_116;
    temp_121 = fma(temp_93, temp_114, temp_104);
    temp_122 = fma(temp_93, temp_117, temp_107);
    temp_123 = fma(temp_93, temp_117, temp_110);
    temp_124 = clamp(temp_93 * temp_120, 0.0, 1.0);
    temp_125 = texture(fp_t_tcb_C, vec4(temp_121, temp_122, float(int(temp_101)), temp_124));
    temp_126 = texture(fp_t_tcb_C, vec4(temp_118, temp_122, float(int(temp_101)), temp_124));
    temp_127 = texture(fp_t_tcb_C, vec4(temp_118, temp_123, float(int(temp_101)), temp_124));
    temp_128 = texture(fp_t_tcb_C, vec4(temp_121, temp_123, float(int(temp_101)), temp_124));
    temp_129 = temp_57 != 0;
    temp_130 = floatBitsToInt(temp_121);
    temp_131 = temp_125;
    if (!temp_129)
    {
        temp_130 = -1;
    }
    temp_132 = temp_130;
    temp_133 = temp_132;
    temp_134 = temp_128;
    if (!temp_129)
    {
        temp_131 = 0.0;
    }
    temp_135 = temp_131;
    temp_136 = temp_135;
    if (!(!temp_129))
    {
        temp_137 = temp_57 + -1;
        temp_138 = temp_137 << 2;
        temp_139 = temp_138 == 0;
        temp_140 = temp_138 == 4;
        temp_141 = temp_138 == 8;
        temp_142 = temp_138 == 12;
        temp_143 = intBitsToFloat(temp_138);
        if (temp_139)
        {
            temp_143 = fp_c4.data[65].x;
        }
        temp_144 = temp_143;
        temp_145 = temp_144;
        if (temp_140)
        {
            temp_145 = fp_c4.data[65].y;
        }
        temp_146 = temp_145;
        temp_147 = temp_146;
        if (temp_141)
        {
            temp_147 = fp_c4.data[65].z;
        }
        temp_148 = temp_147;
        temp_149 = temp_148;
        if (temp_142)
        {
            temp_149 = fp_c4.data[65].w;
        }
        temp_150 = temp_149;
        if (temp_139)
        {
            temp_119 = fp_c3.data[0x315].x;
        }
        temp_151 = temp_119;
        temp_152 = temp_151;
        if (temp_140)
        {
            temp_152 = fp_c3.data[0x315].y;
        }
        temp_153 = temp_152;
        temp_154 = temp_153;
        if (temp_141)
        {
            temp_154 = fp_c3.data[0x315].z;
        }
        temp_155 = temp_154;
        temp_156 = temp_155;
        if (temp_142)
        {
            temp_156 = fp_c3.data[0x315].w;
        }
        temp_157 = temp_156;
        temp_158 = temp_47 + (-(temp_157));
        temp_133 = !(!(temp_158 < temp_150)) ? temp_137 : -1;
        temp_136 = clamp(temp_158 * (1.0 / temp_150), 0.0, 1.0);
    }
    temp_159 = temp_133;
    temp_160 = temp_136;
    temp_161 = !(temp_47 < fp_c4.data[64].y);
    temp_162 = (temp_126 + temp_125 + temp_127 + temp_128) * 0.25;
    temp_163 = temp_162;
    if (!(!(temp_159 != -1)))
    {
        temp_164 = min(temp_159, 2) << 4;
        temp_165 = temp_164 == 16;
        temp_166 = temp_164 == 32;
        temp_167 = clamp(uint(max(roundEven(float(temp_159)), 0.0)), 0u, 0xFFFFu);
        if (temp_165)
        {
            temp_80 = temp_74;
        }
        temp_168 = temp_80;
        temp_169 = temp_168;
        if (temp_166)
        {
            temp_169 = temp_75;
        }
        temp_170 = temp_169;
        if (temp_165)
        {
            temp_98 = temp_95;
        }
        temp_171 = temp_98;
        temp_172 = temp_171;
        if (temp_166)
        {
            temp_172 = temp_97;
        }
        temp_173 = temp_172;
        temp_174 = 1.0 / temp_170;
        if (temp_165)
        {
            temp_87 = temp_90;
            temp_88 = temp_92;
        }
        temp_175 = temp_87;
        temp_176 = temp_88;
        temp_177 = temp_175;
        temp_178 = temp_176;
        if (temp_166)
        {
            temp_177 = temp_94;
            temp_178 = temp_96;
        }
        temp_179 = temp_177;
        temp_180 = temp_178;
        temp_181 = clamp(temp_174 * temp_173, 0.0, 1.0);
        temp_182 = fma(temp_174, temp_179, temp_104);
        temp_183 = fma(temp_174, temp_180, temp_107);
        temp_184 = fma(temp_174, temp_179, temp_100);
        temp_185 = fma(temp_174, temp_180, temp_110);
        temp_186 = texture(fp_t_tcb_C, vec4(temp_182, temp_183, float(int(temp_167)), temp_181));
        temp_187 = texture(fp_t_tcb_C, vec4(temp_184, temp_183, float(int(temp_167)), temp_181));
        temp_188 = texture(fp_t_tcb_C, vec4(temp_184, temp_185, float(int(temp_167)), temp_181));
        temp_189 = texture(fp_t_tcb_C, vec4(temp_182, temp_185, float(int(temp_167)), temp_181));
        temp_163 = fma(fma(temp_187 + temp_186 + temp_188 + temp_189, 0.25, (-(temp_162))), temp_160, temp_162);
        temp_134 = uintBitsToFloat(temp_167);
    }
    temp_190 = temp_163;
    temp_191 = temp_134;
    temp_192 = temp_191;
    if (temp_161)
    {
        temp_192 = 1.0;
    }
    temp_193 = temp_192;
    temp_194 = fma(temp_66, fp_c3.data[0x317].z, temp_70) + fp_c3.data[0x317].w;
    temp_195 = fma(temp_66, fp_c3.data[0x318].z, temp_71) + fp_c3.data[0x318].w;
    temp_196 = fma(temp_66, fp_c3.data[0x319].z, fma(temp_65, fp_c3.data[0x319].x, temp_69 * fp_c3.data[0x319].y)) + fp_c3.data[0x319].w;
    temp_197 = fma(temp_66, fp_c3.data[0x31A].z, temp_72) + fp_c3.data[0x31A].w;
    temp_198 = temp_193;
    if (!temp_161)
    {
        temp_199 = 1.0 / temp_197;
        temp_200 = temp_195 * temp_199;
        temp_201 = fma(gl_FragCoord.x, 0.0671105608, gl_FragCoord.y * 0.00583714992);
        temp_202 = (temp_201 + (-(floor(temp_201)))) * 52.9829178;
        temp_203 = temp_194 * temp_199;
        temp_204 = temp_196 * temp_199;
        temp_205 = (temp_202 + (-(floor(temp_202)))) * 6.28318548 * 0.159154937;
        temp_206 = floor(fma(temp_203, fp_c5.data[1].z, -0.5)) + 0.5;
        temp_207 = sin((temp_205 - roundEven(temp_205)) * 6.28318548);
        temp_208 = temp_206 * fp_c5.data[2].x;
        temp_209 = floor(fma(temp_200, fp_c5.data[1].w, -0.5)) + 0.5;
        temp_210 = cos((temp_205 - roundEven(temp_205)) * 6.28318548);
        temp_211 = temp_209 * fp_c5.data[2].y;
        temp_212 = textureGather(fp_t_tcb_E, vec2(temp_208, temp_211), temp_204).xyzw;
        temp_213 = textureGather(fp_t_tcb_E, vec2(fma(temp_207, (-(fp_c4.data[63].y)), temp_208), fma(temp_210, (-(fp_c4.data[63].y)), temp_211)), temp_204).xyzw;
        temp_214 = textureGather(fp_t_tcb_E, vec2(fma((-(temp_210)), fp_c4.data[63].x, temp_208), fma(temp_207, fp_c4.data[63].x, temp_211)), temp_204).xyzw;
        temp_215 = fma(temp_203, fp_c5.data[1].z, (-(temp_206)));
        temp_216 = fma(temp_200, fp_c5.data[1].w, (-(temp_209)));
        temp_217 = (-(temp_215)) + 1.0;
        temp_218 = (-(temp_216)) + 1.0;
        temp_219 = fp_c4.data[63].w * 16.0;
        temp_220 = fma(fma(temp_216, temp_215 * temp_212.y, fma(temp_218, fma(temp_212.w, temp_217, temp_215 * temp_212.z), temp_216 * (temp_212.x * temp_217))), 4.0, fma(temp_216, temp_215 * temp_213.y, fma(temp_218, fma(temp_217, temp_213.w, temp_215 * temp_213.z), temp_216 * (temp_217 * temp_213.x))) * 2.0);
        temp_221 = fma(fma(temp_216, temp_215 * temp_214.y, fma(temp_218, fma(temp_217, temp_214.w, temp_215 * temp_214.z), temp_216 * (temp_217 * temp_214.x))), 2.0, temp_220);
        temp_222 = temp_221 >= temp_219;
        temp_223 = temp_220;
        if (temp_222)
        {
            temp_223 = 1.0;
        }
        temp_224 = temp_223;
        temp_198 = temp_224;
        if (!temp_222)
        {
            temp_225 = textureGather(fp_t_tcb_E, vec2(fma(temp_210, fp_c4.data[63].x, temp_208), fma((-(temp_207)), fp_c4.data[63].x, temp_211)), temp_204).xyzw;
            temp_226 = textureGather(fp_t_tcb_E, vec2(fma(temp_207, fp_c4.data[63].y, temp_208), fma(temp_210, fp_c4.data[63].y, temp_211)), temp_204).xyzw;
            temp_227 = fma(fma(temp_216, temp_215 * temp_225.y, fma(temp_218, fma(temp_217, temp_225.w, temp_215 * temp_225.z), temp_216 * (temp_217 * temp_225.x))), 2.0, temp_221);
            temp_228 = fma(fma(temp_216, temp_215 * temp_226.y, fma(temp_218, fma(temp_217, temp_226.w, temp_215 * temp_226.z), temp_216 * (temp_217 * temp_226.x))), 2.0, temp_227);
            temp_229 = temp_228 >= temp_219;
            temp_230 = temp_227;
            if (temp_229)
            {
                temp_230 = 1.0;
            }
            temp_231 = temp_230;
            temp_198 = temp_231;
            if (!temp_229)
            {
                temp_232 = temp_210 * (-(fp_c4.data[63].y));
                temp_233 = temp_210 * fp_c4.data[63].x;
                temp_234 = temp_210 * fp_c4.data[63].y;
                temp_235 = textureGather(fp_t_tcb_E, vec2(temp_208 + fma(temp_207, (-(fp_c4.data[63].y)), (-(temp_233))), temp_211 + fma(temp_207, fp_c4.data[63].x, temp_232)), temp_204).xyzw;
                temp_236 = textureGather(fp_t_tcb_E, vec2(temp_208 + fma(temp_207, (-(fp_c4.data[63].y)), temp_233), temp_211 + fma((-(temp_207)), fp_c4.data[63].x, temp_232)), temp_204).xyzw;
                temp_237 = textureGather(fp_t_tcb_E, vec2(temp_208 + fma(temp_207, fp_c4.data[63].y, (-(temp_233))), temp_211 + fma(temp_207, fp_c4.data[63].x, temp_234)), temp_204).xyzw;
                temp_238 = textureGather(fp_t_tcb_E, vec2(temp_208 + fma(temp_207, fp_c4.data[63].y, temp_233), temp_211 + fma((-(temp_207)), fp_c4.data[63].x, temp_234)), temp_204).xyzw;
                temp_198 = clamp(fma(temp_228 + fma(temp_216, temp_215 * temp_235.y, fma(temp_218, fma(temp_217, temp_235.w, temp_215 * temp_235.z), temp_216 * (temp_217 * temp_235.x))) + fma(temp_216, temp_215 * temp_236.y, fma(temp_218, fma(temp_217, temp_236.w, temp_215 * temp_236.z), temp_216 * (temp_217 * temp_236.x))) + fma(temp_216, temp_215 * temp_237.y, fma(temp_218, fma(temp_217, temp_237.w, temp_215 * temp_237.z), temp_216 * (temp_217 * temp_237.x))) + fma(temp_216, temp_215 * temp_238.y, fma(temp_218, fma(temp_217, temp_238.w, temp_215 * temp_238.z), temp_216 * (temp_217 * temp_238.x))), 0.0625, (-(fp_c4.data[63].z))) * (1.0 / (fp_c4.data[63].w + (-(fp_c4.data[63].z)))), 0.0, 1.0);
            }
        }
    }
    temp_239 = temp_198;
    temp_240 = textureGather(fp_t_tcb_A, vec2(temp_0, temp_1), 0).xyzw;
    temp_241 = fp_c3.data[120].y * fp_c3.data[17].w * (1.0 / (temp_2 + fp_c3.data[15].y));
    temp_242 = gl_FragCoord.x + 0.5;
    temp_243 = gl_FragCoord.y + 0.5;
    temp_244 = temp_242 + (-(floor(temp_242)));
    temp_245 = temp_243 + (-(floor(temp_243)));
    temp_246 = (-(abs((-(temp_2)) + temp_240.y))) + abs((-(temp_2)) + temp_240.w);
    temp_247 = abs((-(temp_2)) + temp_240.x) + (-(abs((-(temp_2)) + temp_240.z)));
    temp_248 = texture(fp_t_tcb_12, vec2(fma(2.0 * fp_c3.data[18].z, (-(temp_244)) + clamp(fma(temp_241, temp_246 + temp_247, temp_244), 0.0, 1.0), temp_0), fma(2.0 * fp_c3.data[18].w, (-(temp_245)) + clamp(fma(temp_241, temp_246 + (-(temp_247)), temp_245), 0.0, 1.0), temp_1))).x;
    temp_249 = temp_47 > fp_c4.data[64].x;
    temp_250 = 2.0;
    if (!temp_249)
    {
        temp_250 = 1.0;
        temp_4 = 0.0;
    }
    temp_251 = temp_250;
    temp_252 = temp_4;
    temp_253 = temp_251;
    temp_254 = temp_252;
    if (!(!temp_249))
    {
        temp_255 = 1.0 / temp_197;
        // o2n: four depths of the map in place of one, each compared and weighted
        // bilinearly (the weights of the game's own near filter above), not one
        // compare that is 0 or 1. The four come from one gather, as the near
        // filter's do.
        vec2 o2n_size = vec2(textureSize(fp_t_tcb_10, 0));
        vec2 o2n_t = vec2(temp_194 * temp_255, temp_195 * temp_255) * o2n_size - 0.5;
        vec2 o2n_i = floor(o2n_t);
        vec2 o2n_f = o2n_t - o2n_i;
        vec4 o2n_d = textureGather(fp_t_tcb_10, (o2n_i + 0.5) / o2n_size, 0);
        float o2n_z = clamp(0.0 + temp_196, 0.0, 1.0);
        vec4 o2n_lit = vec4(not(greaterThan(vec4(o2n_z), o2n_d)));
        temp_256 = o2n_d.w;
        temp_253 = mix(mix(o2n_lit.w, o2n_lit.z, o2n_f.x), mix(o2n_lit.x, o2n_lit.y, o2n_f.x), o2n_f.y);
        temp_254 = clamp((temp_47 + (-(fp_c4.data[64].x))) * (1.0 / (fp_c4.data[64].y + (-(fp_c4.data[64].x)))), 0.0, 1.0);
    }
    temp_257 = temp_253;
    temp_258 = temp_254;
    out_attr0.x = temp_248;
    out_attr0.y = fma(clamp(fma(temp_47, fp_c4.data[66].x, (-(fp_c4.data[66].y))), 0.0, 1.0), (-(temp_190)) + 1.0, temp_190);
    out_attr0.z = 1.0;
    out_attr0.w = fma((-(temp_239)) + temp_257, temp_258, temp_239);
    return;
}
