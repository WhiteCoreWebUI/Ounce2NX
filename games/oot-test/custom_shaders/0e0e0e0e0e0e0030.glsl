// Replacement for 5b2bb0924ecc403b, the sum of the volumetric fog along the view, under
// Volumetric fog Off only (patches/86-volumetric-fog.ini).
// Under Volumetric fog Off, the game's fog dispatches are left out (gpu_skip),
// but the volumes they filled before the switch stay in memory, and the scene's
// composite keeps sampling the sums of the view (images 4A, 48, 4C) from two
// sets in turns, frame by frame. With nothing writing them any more, one set
// kept the last fog and the other did not: the haze came and went every frame
// (Forest Temple, Sacred Forest Meadow, fork issue #11). This writes zeros
// (no in-scatter, no extinction, no sky share: no fog, the look of a boot with
// Off) to the same images over the game's own bounds, every frame, so both
// sets are cleared within two frames and stay clear. No texture reads.
#version 450 core
#extension GL_ARB_gpu_shader_int64 : enable
#extension GL_ARB_shader_ballot : enable
#extension GL_ARB_shader_group_vote : enable
#extension GL_EXT_shader_image_load_formatted : enable
#extension GL_EXT_texture_shadow_lod : enable
#extension GL_ARB_compute_shader : enable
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

layout (binding = 1, std140) uniform _cp_c3
{
    precise vec4 data[4096];
} cp_c3;

layout (binding = 0) uniform sampler3D cp_t_tcb_A;
layout (binding = 1) uniform sampler3D cp_t_tcb_8;
layout (binding = 2) uniform sampler3D cp_t_tcb_C;
layout (binding = 0, rgba8) uniform image3D cp_i_tcb_4A_rgba8;
layout (binding = 1, rgba8) uniform image3D cp_i_tcb_48_rgba8;
layout (binding = 2, rgba8) uniform image3D cp_i_tcb_4C_rgba8;
layout (local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

void main()
{
    // The game's bounds (5b2bb0924ecc403b, b78bb1280606e796): the grid the
    // fog buffer names (c3[32], a share of 128x72x96) and one cell more,
    // only in the first z layer of workgroups.
    int nx = int(ceil(cp_c3.data[32].x * 128.0));
    int ny = int(ceil(cp_c3.data[32].y * 72.0));
    int nz = min(int(ceil(cp_c3.data[32].z * 96.0)) + 1, 96);
    int x = (int(gl_WorkGroupID.x) << 3) + int(gl_LocalInvocationID.x);
    int y = (int(gl_WorkGroupID.y) << 3) + int(gl_LocalInvocationID.y);
    if (0 != int(gl_WorkGroupID.z) || nz <= 0 || x >= min(nx + 1, 128) || y >= min(ny + 1, 72))
    {
        return;
    }
    for (int z = 0; z < nz; z++)
    {
        imageStore(cp_i_tcb_4A_rgba8, ivec3(x, y, z), vec4(0.0));
        imageStore(cp_i_tcb_48_rgba8, ivec3(x, y, z), vec4(0.0));
        imageStore(cp_i_tcb_4C_rgba8, ivec3(x, y, z), vec4(0.0));
    }
}
