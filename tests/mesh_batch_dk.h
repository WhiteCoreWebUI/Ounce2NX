/* The part of deko3d's interface that nvn_dk.c's mesh draw code uses, for
   tests/mesh_batch.c: its commands go into lists there and a model GPU runs
   them. The names and fields are deko3d's (fincs, zlib licence); the opaque
   types are the model's own. */
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef uint64_t DkGpuAddr;
typedef uint32_t DkResHandle;
typedef uintptr_t DkCmdList;
typedef struct ModelBlock *DkMemBlock;
typedef struct ModelCmdBuf *DkCmdBuf;
typedef struct ModelQueue *DkQueue;
typedef struct ModelDevice *DkDevice;
typedef struct ModelSwapchain *DkSwapchain;
typedef struct {
    uint64_t want, done;
} DkFence;
typedef struct {
    uint32_t kind; /* the model's SH_* */
    const void *host; /* its NvnShader */
} DkShader;
typedef struct {
    uint64_t none;
} DkImage, DkImageLayout, DkImageDescriptor, DkSamplerDescriptor;
typedef struct {
    uint32_t mipLevelOffset, layerOffset;
} DkImageView;
typedef struct {
    uint32_t fillRectangleEnable : 1;
    uint32_t depthBiasEnableMask : 3;
} DkRasterizerState;
enum { DkCompareOp_Less = 2, DkCompareOp_Equal = 3, DkStencilOp_Keep = 1 };
typedef struct {
    uint32_t depthTestEnable : 1;
    uint32_t depthWriteEnable : 1;
    uint32_t stencilTestEnable : 1;
    uint32_t : 1;
    uint32_t depthCompareOp : 4;
    uint32_t : 24;
    uint32_t stencilFrontFailOp : 4;
    uint32_t stencilFrontPassOp : 4;
    uint32_t stencilFrontDepthFailOp : 4;
    uint32_t stencilFrontCompareOp : 4;
    uint32_t stencilBackFailOp : 4;
    uint32_t stencilBackPassOp : 4;
    uint32_t stencilBackDepthFailOp : 4;
    uint32_t stencilBackCompareOp : 4;
} DkDepthStencilState;
typedef struct {
    uint32_t x, y, z, width, height, depth;
} DkImageRect;
typedef struct {
    float x, y, width, height, near, far;
} DkViewport;
typedef struct {
    uint32_t x, y, width, height;
} DkScissor;
typedef struct {
    DkGpuAddr addr;
    uint32_t size;
} DkBufExtents;
typedef struct {
    DkGpuAddr addr;
    uint32_t rowLength, imageHeight;
} DkCopyBuf;
typedef enum { DkResult_Success, DkResult_Fail, DkResult_Timeout } DkResult;
typedef enum {
    DkImageFormat_None,
    DkImageFormat_RGBX8_Unorm,
    DkImageFormat_RGBA8_Unorm,
    DkImageFormat_BGRX8_Unorm,
    DkImageFormat_BGRA8_Unorm,
    DkImageFormat_ZF32
} DkImageFormat;
typedef enum {
    DkStage_Vertex,
    DkStage_TessCtrl,
    DkStage_TessEval,
    DkStage_Geometry,
    DkStage_Fragment,
    DkStage_Compute,
    DkStage_MaxGraphics = DkStage_Compute
} DkStage;
enum { DkStageFlag_Geometry = 1u << DkStage_Geometry, DkStageFlag_GraphicsMask = 0x1F, DkStageFlag_Compute = 0x20 };
typedef enum {
    DkBarrier_None,
    DkBarrier_Tiles,
    DkBarrier_Fragments,
    DkBarrier_Primitives,
    DkBarrier_Full
} DkBarrier;
enum {
    DkInvalidateFlags_Image = 1,
    DkInvalidateFlags_Shader = 2,
    DkInvalidateFlags_Descriptors = 4,
    DkInvalidateFlags_Zcull = 8,
    DkInvalidateFlags_L2Cache = 16
};
typedef enum { DkCounter_ZPassPixelCount, DkCounter_Timestamp } DkCounter;
typedef enum { DkPrimitive_Points, DkPrimitive_Lines, DkPrimitive_Triangles } DkPrimitive;
typedef enum { DkIdxFormat_Uint16 = 1, DkIdxFormat_Uint32 } DkIdxFormat;
#define DK_MEMBLOCK_ALIGNMENT 0x1000
#define DK_NUM_UNIFORM_BUFS 16
#define DK_NUM_STORAGE_BUFS 16
#define DK_NUM_TEXTURE_BINDINGS 32
#define DK_NUM_IMAGE_BINDINGS 8
enum { DkMemBlockFlags_CpuUncached = 1, DkMemBlockFlags_GpuCached = 4, DkMemBlockFlags_GpuUncached = 8 };
typedef struct {
    DkDevice device;
    uint32_t size, flags;
    void *storage;
} DkMemBlockMaker;
typedef void (*DkCmdBufAddMemFunc)(void *user, DkCmdBuf cb, size_t min);
typedef struct {
    void *userData;
    DkCmdBufAddMemFunc cbAddMem;
} DkCmdBufMaker;

void dkMemBlockMakerDefaults(DkMemBlockMaker *m, DkDevice d, uint32_t size);
void *dkMemBlockGetCpuAddr(DkMemBlock m);
DkGpuAddr dkMemBlockGetGpuAddr(DkMemBlock m);
void dkMemBlockDestroy(DkMemBlock m);
void dkCmdBufMakerDefaults(DkCmdBufMaker *m, DkDevice d);
DkCmdBuf dkCmdBufCreate(const DkCmdBufMaker *m);
void dkCmdBufDestroy(DkCmdBuf cb);
void dkCmdBufAddMemory(DkCmdBuf cb, DkMemBlock m, uint32_t off, uint32_t size);
DkCmdList dkCmdBufFinishList(DkCmdBuf cb);
void dkCmdBufClear(DkCmdBuf cb);
void dkCmdBufSignalFence(DkCmdBuf cb, DkFence *f, bool flush);
void dkCmdBufBarrier(DkCmdBuf cb, DkBarrier b, uint32_t inval);
void dkCmdBufBindShaders(DkCmdBuf cb, uint32_t mask, const DkShader *const *sh, uint32_t n);
void dkCmdBufBindUniformBuffers(DkCmdBuf cb, DkStage st, uint32_t first, const DkBufExtents *e,
                                uint32_t n);
void dkCmdBufBindStorageBuffers(DkCmdBuf cb, DkStage st, uint32_t first, const DkBufExtents *e,
                                uint32_t n);
void dkCmdBufBindTextures(DkCmdBuf cb, DkStage st, uint32_t first, const DkResHandle *h, uint32_t n);
void dkCmdBufBindImages(DkCmdBuf cb, DkStage st, uint32_t first, const DkResHandle *h, uint32_t n);
void dkCmdBufCopyImageToBuffer(DkCmdBuf cb, const DkImageView *v, const DkImageRect *r,
                               const DkCopyBuf *b, uint32_t flags);
void dkCmdBufBindIdxBuffer(DkCmdBuf cb, DkIdxFormat f, DkGpuAddr a);
void dkCmdBufBindImageDescriptorSet(DkCmdBuf cb, DkGpuAddr a, uint32_t n);
void dkCmdBufBindSamplerDescriptorSet(DkCmdBuf cb, DkGpuAddr a, uint32_t n);
void dkCmdBufDispatchCompute(DkCmdBuf cb, uint32_t x, uint32_t y, uint32_t z);
void dkCmdBufDispatchComputeIndirect(DkCmdBuf cb, DkGpuAddr a);
void dkCmdBufDraw(DkCmdBuf cb, DkPrimitive p, uint32_t count, uint32_t inst, uint32_t first,
                  uint32_t base);
void dkCmdBufDrawIndirect(DkCmdBuf cb, DkPrimitive p, DkGpuAddr a);
void dkCmdBufDrawIndexed(DkCmdBuf cb, DkPrimitive p, uint32_t count, uint32_t inst, uint32_t first,
                         int32_t vofs, uint32_t base);
void dkCmdBufDrawIndexedIndirect(DkCmdBuf cb, DkPrimitive p, DkGpuAddr a);
void dkCmdBufPushData(DkCmdBuf cb, DkGpuAddr a, const void *d, uint32_t n);
void dkCmdBufPushConstants(DkCmdBuf cb, DkGpuAddr a, uint32_t n, uint32_t off, uint32_t size,
                           const void *d);
void dkCmdBufReportCounter(DkCmdBuf cb, DkCounter c, DkGpuAddr a);
void dkQueueSubmitCommands(DkQueue q, DkCmdList l);
void dkQueueFlush(DkQueue q);
void dkQueueWaitIdle(DkQueue q);
bool dkQueueIsInErrorState(DkQueue q);
DkResult dkFenceWait(DkFence *f, int64_t ns);
