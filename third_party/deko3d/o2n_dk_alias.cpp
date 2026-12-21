// Ounce2NX: an uncompressed alias of one level of a block-compressed image
// (include/o2n/bcalias.h). A game renders into a BC texture through a view
// whose texel is as large as a block; deko3d sizes such a target from the
// image's texels and its own block height for the view format
// (ImageInfo::fromImageView), so the runtime binds this alias instead: a
// one-level image of the view's format, the level's size in blocks, its
// block height (DkImageFlags_CustomTileSize) and its address. For an image
// 2D per layer (2D, arrays, cube maps) the alias is 2D and one layer, at the
// level's offset plus the layer's (deko3d's layer stride); for a 3D image it
// is 3D, the level's slices and block depth (the runtime picks the slice as
// for any 3D target). Every alias is checked against deko3d's own layout of
// the compressed level: calcLevelOffset for where the level starts,
// m_layerSize for the layer stride, and fromImageView of both (the level and
// layer of the compressed image in its own format, the alias as it is) for
// address, width in bytes, rows, slices and tile mode; anything that differs
// refuses the alias. Needs source/dk_image.h (upstream's, unmodified).
#include <string.h>

#include "dk_image.h"
#include "o2n/bcalias.h"

using namespace dk::detail;

extern "C" const char* o2n_dk_image_alias(DkImage* out, DkImage const* base, DkDevice dev,
                                          uint32_t level, uint32_t layer, uint32_t format,
                                          O2nBcaAlias* info)
{
	Image const* b = base; // DkImage is dk::detail::Image inside deko3d (__DK_INTERNAL__)
	bool vol = b->m_dimsPerLayer == 3;
	if (b->m_flags & DkImageFlags_PitchLinear)
		return "the image is pitch linear";
	if ((b->m_dimsPerLayer != 2 && !vol) || b->m_numSamplesLog2 != DkMsMode_1x || b->m_tileW)
		return "the image is not 2D per layer or 3D, of one sample";
	if (vol ? b->m_tileH || b->m_hasLayers : b->m_tileD)
		return "the image's blocks are not as deko3d makes them";
	if (b->m_blockW <= 1 && b->m_blockH <= 1)
		return "the image is not block-compressed";
	if (level >= b->m_mipLevels)
		return "no such level";
	if (b->m_bytesPerBlock & (b->m_bytesPerBlock - 1))
		return "the image's block is not a power of two bytes";

	O2nBcaChain c = {b->m_dimensions[0], b->m_dimensions[1],
	                 vol ? b->m_dimensions[2] : 1u, b->m_mipLevels,
	                 vol ? 1u : b->m_dimensions[2], b->m_blockW, b->m_blockH,
	                 b->m_bytesPerBlock, b->m_tileH, b->m_tileD};
	O2nBcaLevel l = o2n_bca_level(&c, level);
	if (layer >= (vol ? l.d : b->m_dimensions[2]))
		return vol ? "no such slice at the level" : "no such layer";
	if (l.offset != b->calcLevelOffset(level) ||
	    l.offset + l.bytes != b->calcLevelOffset(level + 1))
		return "the level offsets are not deko3d's";
	if (b->m_hasLayers && o2n_bca_layer_size(&c, true) != b->m_layerSize)
		return "the layer stride is not deko3d's";
	if (!o2n_bca_alias_matches(&c, level))
		return level ? "the alias would not lie on the level"
		             : "level 0's block is taller or deeper than twice the level";

	DkImageLayoutMaker m;
	dkImageLayoutMakerDefaults(&m, dev);
	m.type = vol ? DkImageType_3D : DkImageType_2D;
	m.format = (DkImageFormat)format;
	m.flags = DkImageFlags_UsageRender | DkImageFlags_CustomTileSize |
	          (vol ? 0 : DkImageFlags_Usage2DEngine);
	m.dimensions[0] = l.w;
	m.dimensions[1] = l.h;
	m.dimensions[2] = vol ? l.d : 1;
	m.mipLevels = 1;
	m.tileSize = (DkTileSize)(vol ? l.tile_d : l.tile_h);
	DkImageLayout lay;
	dkImageLayoutInitialize(&lay, &m);
	ImageLayout const* a = &lay;
	if (a->m_bytesPerBlock != b->m_bytesPerBlock || a->m_blockW != 1 || a->m_blockH != 1)
		return "the view's texel is not the image's block";
	if (a->m_tileH != l.tile_h || a->m_tileD != l.tile_d || a->m_storageSize > l.bytes)
		return "deko3d lays the alias out otherwise";
	if (a->m_memKind != b->m_memKind)
		return "the alias would get another page kind";

	// A 3D alias is the level's whole volume: the target's slice is picked
	// later, as for the image itself.
	uint64_t off = l.offset + (vol ? 0 : (uint64_t)layer * b->m_layerSize);
	if (off + a->m_storageSize > b->m_storageSize)
		return "the alias reaches past the image";
	Image* o = out;
	memcpy(static_cast<ImageLayout*>(o), a, sizeof(ImageLayout));
	o->m_iova = b->m_iova + off;
	o->m_memBlock = b->m_memBlock;
	o->m_memOffset = b->m_memOffset + (uint32_t)off;

	// deko3d's targets of both: the compressed level (and layer) as deko3d
	// itself would address it, and the alias.
	DkImageView vb, va;
	dkImageViewDefaults(&vb, base);
	vb.type = vol ? DkImageType_3D : DkImageType_2D;
	vb.mipLevelOffset = (uint8_t)level;
	vb.layerOffset = (uint16_t)(vol ? 0 : layer);
	dkImageViewDefaults(&va, out);
	ImageInfo ib, ia;
	ib.fromImageView(&vb, ImageInfo::TransferCopy);
	ia.fromImageView(&va, ImageInfo::TransferCopy);
	if (ib.m_iova != ia.m_iova || ib.m_horizontal * ib.m_bytesPerBlock != ia.m_horizontal * ia.m_bytesPerBlock ||
	    ib.m_vertical != ia.m_vertical || ib.m_tileMode != ia.m_tileMode ||
	    ib.m_width != ia.m_width || ib.m_height != ia.m_height || ib.m_depth != ia.m_depth ||
	    ib.m_arrayMode != ia.m_arrayMode || ia.m_isLinear)
		return "deko3d addresses the alias otherwise than the level";
	if (info) {
		info->w = l.w;
		info->h = l.h;
		info->d = l.d;
		info->tile_h = l.tile_h;
		info->tile_d = l.tile_d;
		info->offset = off;
		info->bytes = a->m_storageSize;
		info->layer_size = b->m_layerSize;
	}
	return nullptr;
}
