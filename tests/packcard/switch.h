#pragma once
/* The part of libnx that src/runtime/packcard.c uses, for tests/packcard.c
 * (which plays the SD card). */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef uint64_t u64;
typedef int64_t s64;
typedef u32 Result;
typedef u32 Handle;

#define R_SUCCEEDED(r) ((r) == 0)
#define R_FAILED(r) ((r) != 0)
#define R_MODULE(r) ((u32)(r) & 0x1ffu)
#define R_DESCRIPTION(r) (((u32)(r) >> 9) & 0x1fffu)
#define FS_MAX_PATH 0x301
#define CUR_PROCESS_HANDLE ((Handle)0xffff8001u)

typedef enum { InfoType_ProgramId = 18 } InfoType;
typedef enum { SplConfigItem_Dummy = 0 } SplConfigItem;
enum { FsSaveDataSpaceId_User = 1 };
enum { FsSaveDataType_Cache = 5 };

typedef struct {
    u64 application_id;
    u64 uid[2];
    u64 system_save_data_id;
    u8 save_data_type;
    u8 save_data_rank;
    u16 save_data_index;
    u32 pad_x24;
    u64 unk_x28;
    u64 unk_x30;
    u64 unk_x38;
} FsSaveDataAttribute;

typedef struct {
    s64 save_data_size;
    s64 journal_size;
    u64 available_size;
    u64 owner_id;
    u32 flags;
    u8 save_data_space_id;
    u8 unk;
    u8 padding[0x1a];
} FsSaveDataCreationInfo;

typedef struct {
    u32 size;
    u8 type;
    u8 reserved[0x0b];
} FsSaveDataMetaInfo;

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
Result fsCreateSaveDataFileSystem(const FsSaveDataAttribute *attr,
                                  const FsSaveDataCreationInfo *crt,
                                  const FsSaveDataMetaInfo *meta);
Result fsFsOpenFile(FsFileSystem *fs, const char *path, u32 mode, FsFile *out);
Result fsFsCreateFile(FsFileSystem *fs, const char *path, s64 size, u32 option);
Result fsFsDeleteFile(FsFileSystem *fs, const char *path);
Result fsFsCommit(FsFileSystem *fs);
Result fsFileGetSize(FsFile *f, s64 *out);
Result fsFileWrite(FsFile *f, s64 off, const void *buf, u64 size, u32 option);
void fsFileClose(FsFile *f);
void fsSetPriority(FsPriority p);

Result svcGetInfo(u64 *out, u32 id0, Handle handle, u64 id1);
Result splInitialize(void);
Result splGetConfig(SplConfigItem item, u64 *out);
void splExit(void);

u64 armGetSystemTick(void);
void svcSleepThread(s64 ns);
u64 armTicksToNs(u64 t);
