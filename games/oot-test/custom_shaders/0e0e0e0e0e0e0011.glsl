// Replacement for cd609edc78b467d8, a grass shadow pixel shader (Foliage turf1/turf4): its
// alpha test reads the point's sprite coordinate (generic 5 on the Switch 2,
// which no mesh output writes here) as gl_PointCoord, with layer 0, so each
// point draws a blade's shape instead of a whole square.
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

layout (binding = 1, std140) uniform _fp_c5
{
    precise vec4 data[4096];
} fp_c5;

layout (binding = 0) uniform sampler2DArray fp_t_tcb_8;

layout (location = 0) out vec4 out_attr0;


void main()
{
    precise float temp_0;
    bool temp_1;
    temp_0 = texture(fp_t_tcb_8, vec3(gl_PointCoord.x, gl_PointCoord.y, float(int(clamp(uint(max(roundEven(0.0), 0.0)), 0u, 0xFFFFu))))).w;
    temp_1 = !(temp_0 < fp_c5.data[27].x);
    if (!temp_1)
    {
        discard;
    }
    if (!temp_1)
    {
        out_attr0.x = intBitsToFloat(undef);
        out_attr0.y = intBitsToFloat(undef);
        out_attr0.z = intBitsToFloat(undef);
        out_attr0.w = intBitsToFloat(undef);
        return;
    }
    out_attr0.x = 1.0;
    out_attr0.y = 1.0;
    out_attr0.z = 1.0;
    out_attr0.w = 1.0;
    return;
}
