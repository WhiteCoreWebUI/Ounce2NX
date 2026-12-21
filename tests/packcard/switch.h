#pragma once
/* The part of libnx that src/runtime/packcard.c uses, for tests/packcard.c
 * (which plays the SD card). */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef uint8_t u8;
typedef uint32_t u32;
typedef uint64_t u64;
typedef int64_t s64;
typedef u32 Result;

#define R_SUCCEEDED(r) ((r) == 0)
#define R_FAILED(r) ((r) != 0)
#define FS_MAX_PATH 0x301

typedef struct {
    u32 session, object_id;
} Service;
typedef struct {
    Service s;
} FsFileSystem;
typedef struct {
    Service s;
} FsFile;
enum { FsOpenMode_Read = 1, FsOpenMode_Write = 2 };
enum { FsWriteOption_None = 0 };
typedef enum { FsPriority_Normal = 0, FsPriority_Low = 2 } FsPriority;

Result smGetService(Service *s, const char *name);
Result serviceConvertToDomain(Service *s);
Result serviceClone(Service *s, Service *out);
void serviceClose(Service *s);
typedef struct {
    bool in_send_pid;
    u32 out_num_objects;
    Service *out_objects;
} TestDispatch;
Result test_dispatch(Service *s, u32 id, TestDispatch p);
#define serviceDispatch(s, id, ...) test_dispatch(s, id, (TestDispatch){__VA_ARGS__})
#define serviceDispatchIn(s, id, in, ...) ((void)(in), test_dispatch(s, id, (TestDispatch){__VA_ARGS__}))

FsFileSystem *fsdevGetDeviceFileSystem(const char *name);
Result fsFsOpenFile(FsFileSystem *fs, const char *path, u32 mode, FsFile *out);
Result fsFsCreateFile(FsFileSystem *fs, const char *path, s64 size, u32 option);
Result fsFsDeleteFile(FsFileSystem *fs, const char *path);
Result fsFileGetSize(FsFile *f, s64 *out);
Result fsFileWrite(FsFile *f, s64 off, const void *buf, u64 size, u32 option);
void fsFileClose(FsFile *f);
void fsSetPriority(FsPriority p);

u64 armGetSystemTick(void);
void svcSleepThread(s64 ns);
u64 armTicksToNs(u64 t);
