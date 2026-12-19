#version 460
// An NVN2 indirect mesh draw (src/runtime/nvn_dk.c mesh_draw): the game's
// {workgroups, first workgroup} record, which the GPU wrote, becomes the
// mesh shader's parameters, its indirect dispatch's workgroup counts and
// the pass-through draw's indirect arguments. The parameter block (words):
// 0 first workgroup (written here), 1 indices a workgroup, 2 the most
// workgroups the outputs have room for (both from the CPU), 3 the game's
// count; 4..6 the dispatch, 8..11 the draw {vertices, instances, first
// vertex, first instance}. Counts past the room are left out. Word 15 at
// MESHFIX_EMPTY (gpu_mesh_empty_skip, from the CPU): with no workgroup to
// run, word 7's gpu_mesh_thin byte becomes 1, so the one workgroup that runs
// anyway skips the mesh body (o2n_mesh.py THIN_KEEP: 255 in 256 workgroup
// numbers, 0 to 11 among them) and writes unused primitives only.
layout(local_size_x = 1) in;
layout(binding = 0, std430) readonly buffer Rec { uint rec[]; };
layout(binding = 1, std430) buffer Par { uint par[]; };

void main()
{
    uint count = rec[0];
    uint n = min(count, par[2]);
    par[0] = rec[1];
    par[3] = count;
    // A dispatch of no workgroups is not known to be safe: one runs, and
    // the draw takes none of its outputs.
    par[4] = max(n, 1u);
    par[5] = 1u;
    par[6] = 1u;
    par[8] = n * par[1];
    par[9] = 1u;
    par[10] = 0u;
    par[11] = 0u;
    if (n == 0u && par[15] == 0x454D5054u)
    {
        par[7] = (par[7] & 0xFFFF00FFu) | 0x100u;
    }
}
