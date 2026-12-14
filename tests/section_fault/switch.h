#pragma once
/* The part of libnx that pack.c, commit.c and giveback.c use, for
 * tests/section_fault_aarch64.c (which plays the kernel). */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>

typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef uint64_t u64;
typedef int32_t s32;
typedef int64_t s64;
typedef u32 Result;
typedef u32 Handle;

#define R_SUCCEEDED(r) ((r) == 0)
#define R_FAILED(r) ((r) != 0)
#define CUR_THREAD_HANDLE 0xFFFF8000u
#define CUR_PROCESS_HANDLE 0xFFFF8001u

enum { Perm_R = 1, Perm_W = 2, Perm_Rw = 3 };
enum {
    InfoType_TotalMemorySize = 6,
    InfoType_UsedMemorySize = 7,
    InfoType_StackRegionAddress = 14,
    InfoType_StackRegionSize = 15
};
typedef enum { ThreadActivity_Runnable = 0, ThreadActivity_Paused = 1 } ThreadActivity;

typedef struct {
    u64 addr, size;
    u32 type, attr, perm, ipc_refcount, device_refcount, padding;
} MemoryInfo;
typedef void VirtmemReservation;

Result svcSetMemoryPermission(void *addr, u64 size, u32 perm);
Result svcMapMemory(void *dst, void *src, u64 size);
Result svcUnmapMemory(void *dst, void *src, u64 size);
Result svcQueryMemory(MemoryInfo *mi, u32 *pi, u64 addr);
Result svcGetThreadId(u64 *out, Handle h);
Result svcGetInfo(u64 *out, u32 id0, Handle h, u64 id1);
Result svcSetThreadActivity(Handle h, ThreadActivity a);
void svcSleepThread(s64 ns);
Result svcGetThreadPriority(s32 *out, Handle h);
Result svcSetThreadPriority(Handle h, u32 prio);
void svcSynchronizePreemptionState(void);
u64 armGetSystemTick(void);
u64 armTicksToNs(u64 t);
void *armGetTls(void);
void virtmemLock(void);
void virtmemUnlock(void);
void *virtmemFindStack(size_t size, size_t guard);
VirtmemReservation *virtmemAddReservation(void *mem, size_t size);
