/*
 * Switch 2 SDK features that have no Switch 1 service, and one SDK call that
 * needs an older Switch 1 command (nn::nifm, at the end). GameShare guests
 * (nn::streamplay, service stpl:u) and the Joy-Con 2 mouse sensor and pointer
 * (nn::hid Jcms and Nmouse). Unhooked, their SDK code asks sm for a service
 * that is never registered (sm defers such a request: the game would wait
 * forever without a word) or sends hid commands the Switch 1's hid does not
 * have. A Switch 1 has no GameShare guest and no mouse sensor, and these
 * answer exactly that: no guest, no display, not connected, no sensor, no
 * pointer state. Calls that open a session (a player action) are not here:
 * the hook table sends them to the missing-function stop, which names them.
 *
 * Semantics (return values, handle encoding, state sizes) are the facts the
 * reference HLE documents for these calls; signatures follow the mangled
 * names: references are pointers, enums and BitFlagSet<32> are 32-bit
 * values, handles are passed by value.
 *
 * Game threads: general registers only, no newlib (app/Makefile).
 */

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "o2n/iface.h"
#include "o2n/log.h"
#include "o2n/s2only.h"
#include "o2n/spin.h"
#include "o2n/util.h"

#define FIRST(what)                                                                                \
    do {                                                                                           \
        static bool once_;                                                                         \
        if (!__atomic_exchange_n(&once_, true, __ATOMIC_RELAXED)) {                                \
            O2N_INFO("s2only: " what);                                                             \
        }                                                                                          \
    } while (0)

/* --- nn::chat (GameChat) ------------------------------------------------------ */

void o2n_s2_chat_initialize(void)
{
    FIRST("nn::chat::Initialize: no GameChat on a Switch 1, no active room");
}

void o2n_s2_chat_finalize(void)
{
    /* The caller owns the room event and finalizes its video storage. */
}

bool o2n_s2_chat_is_chatting(void)
{
    return false;
}

/* GameChat is absent, so no RTC screen/audio capture exists to change.
   The caller still owns its independent screenshot/recording restrictions.
   This is a void SDK setter, not a successful network operation. */
void o2n_s2_chat_screen_sharing_mode(int mode)
{
    if (mode != 0 && mode != 1) {
        static bool once;
        if (!__atomic_exchange_n(&once, true, __ATOMIC_RELAXED)) {
            O2N_ERR("nn::chat::SetScreenSharingMode: unknown offline mode %d", mode);
        }
        return;
    }
    FIRST("nn::chat::SetScreenSharingMode: no active RTC capture on Switch 1");
}

/* Empty offline room snapshot. Only a verified SDK extent is supplied
   by the hook installer; do not touch unknown output layouts. */
bool o2n_s2_chat_room_info(void *out, size_t bytes)
{
    if (!out || !bytes || bytes > 4096) return false;
    o2n_memset(out, 0, bytes);
    return true;
}

void o2n_s2_chat_full_screen(bool show_applet)
{
    if (show_applet) {
        FIRST("nn::chat: full-screen camera applet unavailable offline");
    }
}

void o2n_s2_chat_end_full_screen(void)
{
    /* No RTC layout customization session exists. */
}

void o2n_s2_chat_set_sharing_key(const void *key)
{
    (void)key;
    FIRST("nn::chat: sharing key not sent; no active offline room");
}

void o2n_s2_chat_clear_sharing_key(void)
{
    /* Nothing was sent to a service. */
}

/* A video object owns opaque handles to blank frames. The NVN native-image
   hooks resolve their dimensions and give the textures actual GPU storage.
   Retiring the video invalidates the handles even if its slot is reused. */
enum { CHAT_GROUPS = 16, CHAT_FRAMES = 4, CHAT_GROUP_SHIFT = 2, CHAT_SERIAL_SHIFT = 6 };
typedef struct {
    const uint32_t *owner;
    uint32_t token;
    int32_t width, height;
    uint32_t count;
} ChatVideo;
static ChatVideo g_chat_video[CHAT_GROUPS];
static uint32_t g_chat_serial;
static O2nSpin g_chat_lock = O2N_SPIN_INIT;

static ChatVideo *chat_video(uint32_t token)
{
    ChatVideo *entry = &g_chat_video[(token >> CHAT_GROUP_SHIFT) & (CHAT_GROUPS - 1)];
    return token && entry->token == token ? entry : NULL;
}

size_t o2n_s2_chat_video_size(int width, int height, int count)
{
    /* The SDK's caller provides page-aligned work storage. With the camera
       absent, only the NVN textures need pixel memory. */
    return width >= 32 && width <= 1920 && height >= 32 && height <= 1080 &&
                   count >= 1 && count <= CHAT_FRAMES
               ? 0x1000u
               : 0;
}

void o2n_s2_chat_video_initialize(uint32_t *video, int width, int height, int count,
                                  void *work, size_t size)
{
    if (!video) {
        return;
    }
    size_t required = o2n_s2_chat_video_size(width, height, count);
    if (!required || !work || ((uintptr_t)work & 0xfff) || size < required) {
        O2N_ERR("nn::chat: invalid camera storage arguments (%dx%d x%d)", width, height, count);
        return;
    }
    o2n_spin_lock(&g_chat_lock);
    *video = 0;
    for (uint32_t i = 0; i < CHAT_GROUPS; i++) {
        if (g_chat_video[i].owner == video) {
            g_chat_video[i] = (ChatVideo){0};
            break;
        }
    }
    for (uint32_t i = 0; i < CHAT_GROUPS; i++) {
        if (!g_chat_video[i].token) {
            uint32_t token = 0x80000000u | ((++g_chat_serial & 0x1ffffffu) << CHAT_SERIAL_SHIFT) |
                             (i << CHAT_GROUP_SHIFT);
            g_chat_video[i] = (ChatVideo){video, token, width, height, (uint32_t)count};
            *video = token;
            break;
        }
    }
    o2n_spin_unlock(&g_chat_lock);
    if (!*video) {
        O2N_ERR("nn::chat: camera storage slots exhausted");
    } else {
        FIRST("nn::chat: camera storage initialized with blank frames");
    }
}

void o2n_s2_chat_video_finalize(uint32_t *video)
{
    o2n_spin_lock(&g_chat_lock);
    ChatVideo *entry = video ? chat_video(*video) : NULL;
    if (entry && entry->owner == video) {
        *entry = (ChatVideo){0};
        *video = 0;
    }
    o2n_spin_unlock(&g_chat_lock);
}

uint32_t o2n_s2_chat_video_image(const uint32_t *video, int index)
{
    o2n_spin_lock(&g_chat_lock);
    const ChatVideo *entry = video ? chat_video(*video) : NULL;
    uint32_t handle = entry && entry->owner == video && (uint32_t)index < entry->count
                          ? entry->token | (uint32_t)index
                          : 0;
    o2n_spin_unlock(&g_chat_lock);
    return handle;
}

bool o2n_s2_chat_image_size(uint32_t handle, int32_t *width, int32_t *height)
{
    o2n_spin_lock(&g_chat_lock);
    uint32_t index = handle & (CHAT_FRAMES - 1);
    const ChatVideo *entry = chat_video(handle - index);
    bool valid = entry && index < entry->count;
    if (valid) {
        *width = entry->width;
        *height = entry->height;
    }
    o2n_spin_unlock(&g_chat_lock);
    return valid;
}

/* No camera producer exists on this offline path. A request for an existing
   immutable blank frame does not write the image, so its completion is
   exactly the input dependency, not a newly signaled fence. */
bool o2n_s2_chat_request_blank(void *out, const uint32_t *video, int index,
                               uint64_t pre_lo, uint64_t pre_hi)
{
    if (!out || !o2n_s2_chat_video_image(video, index)) return false;
    o2n_wr64(out, pre_lo);
    o2n_wr64((uint8_t *)out + 8, pre_hi);
    return true;
}

void o2n_s2_chat_start_local(void)
{
    FIRST("nn::chat: local camera has only immutable blank frames offline");
}

void o2n_s2_chat_stop_local(void)
{
    /* No producer to stop. */
}

uint32_t o2n_s2_chat_start_remote(const void *account)
{
    (void)account;
    /* The qualified SDK maps unavailable remote streams to this result. */
    FIRST("nn::chat: remote camera unavailable (0x4e2)");
    return 0x4e2u;
}

void o2n_s2_chat_stop_remote(const void *account)
{
    (void)account;
    /* No remote stream was started. */
}

/* No compatible library applet exists. The original applet helpers return
   0x32e2 if the applet did not accept the request. Do not report a successful
   chat start or configuration, or retain the supplied account ID. */
#define CHAT_RC_APPLET_CANCELLED 0x32e2u

uint32_t o2n_s2_chat_show_start(const void *uid)
{
    (void)uid;
    FIRST("nn::chat: start applet unavailable; request cancelled");
    return CHAT_RC_APPLET_CANCELLED;
}

void o2n_s2_chat_show_guide(void)
{
    FIRST("nn::chat: camera sharing guide unavailable offline");
}

uint32_t o2n_s2_chat_show_config(uint32_t mode)
{
    (void)mode;
    FIRST("nn::chat: camera configuration applet unavailable; request cancelled");
    return CHAT_RC_APPLET_CANCELLED;
}

/* --- nn::streamplay (GameShare) ------------------------------------------------ */

uint64_t o2n_s2_stpl_memory_size(int type, int mode, int n)
{
    (void)type;
    (void)mode;
    (void)n;
    FIRST("nn::streamplay::GetRequiredMemorySize: one page (no Switch 1 service keeps state)");
    return 0x1000;
}

uint32_t o2n_s2_stpl_initialize(int type, int mode, void *work, size_t size)
{
    (void)type;
    (void)mode;
    (void)work;
    (void)size;
    FIRST("nn::streamplay::Initialize: no GameShare on a Switch 1; ready, no session, no guest");
    return 0;
}

void o2n_s2_stpl_finalize(void)
{
    FIRST("nn::streamplay::Finalize: nothing to release");
}

void o2n_s2_stpl_create_displays(int n)
{
    FIRST("nn::streamplay::CreateIndividualDisplays: no guest, no guest display");
    (void)n;
}

void *o2n_s2_stpl_native_window(int guest)
{
    (void)guest;
    FIRST("nn::streamplay::GetNativeWindowHandle: no guest window (NULL)");
    return NULL;
}

void o2n_s2_stpl_connection_state(uint32_t *state)
{
    FIRST("nn::streamplay::GetConnectionState: not connected (0)");
    if (state) {
        *state = 0;
    }
}

void o2n_s2_stpl_set_styles(uint32_t styles)
{
    (void)styles;
    FIRST("nn::streamplay::SetSupportedGuestNpadStyleSet: no guest to apply it to");
}

void o2n_s2_stpl_set_hold(uint32_t hold)
{
    (void)hold;
    FIRST("nn::streamplay::SetGuestNpadJoyHoldType: no guest to apply it to");
}

/* The SDK's own aborts unless its GameShare library was initialized, which
   the Initialize above leaves alone. A game can set the features right after
   Initialize, before it opens a session. */
void o2n_s2_stpl_set_features(uint32_t features)
{
    (void)features;
    FIRST("nn::streamplay::SetSupportedHidFeatureSet: no guest to apply it to");
}

/* The SDK shows its matchmaking applet (0x01000024, which a Switch 1 does
   not have) and answers 0x3d1f when it ends with no guest, leaving the
   session info alone. On a Switch 1 no guest can join, so that is the
   answer. A game then takes the GameShare start as ended without showing an
   error, and finalizes. */
#define STPL_RC_NO_GUEST 0x3d1fu

uint32_t o2n_s2_stpl_open_matchmake(void *session, const void *config)
{
    (void)session;
    (void)config;
    FIRST("nn::streamplay::OpenSessionWithMatchmakeSupport: no guest can join on a Switch 1; "
          "answered as the matchmaking ending with no guest (0x3d1f)");
    return STPL_RC_NO_GUEST;
}

/* No session is ever opened here (above), so there is none to close. A
   game's GameShare streaming step can queue CloseSession when it is asked to
   quit, which can happen before its no-guest finalize has ended the step. */
void o2n_s2_stpl_close_session(void)
{
    FIRST("nn::streamplay::CloseSession: no session was opened (no guest can join on a "
          "Switch 1); nothing to close");
}

uint32_t o2n_s2_stpl_pad_styles(const void *id)
{
    (void)id;
    FIRST("nn::streamplay::GetGuestPadStyleSet: no guest pad (0)");
    return 0;
}

int o2n_s2_stpl_pad_states(void *out, int n, const void *id)
{
    (void)out;
    (void)n;
    (void)id;
    FIRST("nn::streamplay::GetGuestPadStates: no guest pad (0 states)");
    return 0;
}

/* The SDK aborts unless its GameShare library was initialized, which the
   Initialize above leaves alone. The guest pad, six-axis, Jcms and
   vibration reads instead answer a disconnected guest from SDK code. There
   is never a guest; 0 is the vertical hold. */
uint32_t o2n_s2_stpl_guest_hold(void)
{
    FIRST("nn::streamplay::GetGuestNpadJoyHoldType: no guest (vertical, 0)");
    return 0;
}

/* --- nn::hid Joy-Con 2 mouse sensor (Jcms) and pointer (Nmouse) ---------------- */

void o2n_s2_jcms_initialize(void *work, size_t size)
{
    (void)work;
    (void)size;
    FIRST("nn::hid::InitializeJcms: no Joy-Con 2 mouse sensor on a Switch 1");
}

void o2n_s2_jcms_finalize(void)
{
    FIRST("nn::hid::FinalizeJcms: nothing to release");
}

/* The SDK's own encoding: npad id in the low byte, the Jcms type above it. */
uint32_t o2n_s2_jcms_handle(const uint32_t *id, const uint32_t *type)
{
    FIRST("nn::hid::GetJcmsHandle: npad id | type << 8");
    return (id ? *id & 0xFF : 0) | (type ? (*type & 0xFF) << 8 : 0);
}

void o2n_s2_jcms_start(const uint32_t *handle)
{
    (void)handle;
    FIRST("nn::hid::StartJcms: no sensor to start");
}

/* A JcmsState is 32 bytes; cleared means sampling number 0, no movement,
   attributes 0 (not connected). */
void o2n_s2_jcms_state(void *out, const uint32_t *handle)
{
    (void)handle;
    FIRST("nn::hid::GetJcmsState: cleared (no sensor connected)");
    if (out) {
        o2n_memset(out, 0, 32);
    }
}

/* As GetJcmsState: one cleared state, if there is room for one. */
int o2n_s2_jcms_states(void *out, int n, const uint32_t *handle)
{
    (void)handle;
    FIRST("nn::hid::GetJcmsStates: one cleared state (no sensor connected)");
    if (!out || n < 1) {
        return 0;
    }
    o2n_memset(out, 0, 32);
    return 1;
}

void o2n_s2_jcms_stop(const uint32_t *handle)
{
    (void)handle;
    FIRST("nn::hid::StopJcms: no sensor to stop");
}

/* The pointer's ranges as the game set them (InitializeNmouse,
   SetNmousePointerRanges), for GetNmousePointerRanges. */
static int g_nm_range_w, g_nm_range_h;

void o2n_s2_nmouse_initialize(void *work, size_t size, int w, int h)
{
    (void)work;
    (void)size;
    g_nm_range_w = w;
    g_nm_range_h = h;
    FIRST("nn::hid::InitializeNmouse: no Joy-Con 2 mouse pointer on a Switch 1");
}

/* The overload with a pointer type. */
void o2n_s2_nmouse_initialize_type(void *work, size_t size, int w, int h, uint32_t type)
{
    (void)type;
    o2n_s2_nmouse_initialize(work, size, w, h);
}

void o2n_s2_nmouse_set_ranges(int w, int h)
{
    FIRST("nn::hid::SetNmousePointerRanges: kept for GetNmousePointerRanges");
    g_nm_range_w = w;
    g_nm_range_h = h;
}

void o2n_s2_nmouse_get_ranges(int *w, int *h)
{
    FIRST("nn::hid::GetNmousePointerRanges: the ranges the game set");
    if (w) {
        *w = g_nm_range_w;
    }
    if (h) {
        *h = g_nm_range_h;
    }
}

/* RestrictNmousePointer(float, float, float, float): the floats arrive in
   registers this code (built without floating point) leaves alone. */
void o2n_s2_nmouse_restrict(void)
{
    FIRST("nn::hid::RestrictNmousePointer: no pointer to restrict");
}

void o2n_s2_nmouse_area(int x, int y, int w, int h)
{
    (void)x;
    (void)y;
    (void)w;
    (void)h;
    FIRST("nn::hid::SetNmousePointerMovementArea: no pointer to move");
}

void o2n_s2_nmouse_finalize(void)
{
    FIRST("nn::hid::FinalizeNmouse: nothing to release");
}

void o2n_s2_nmouse_sources(uint32_t types)
{
    (void)types;
    FIRST("nn::hid::SetMergedNmouseSourceTypes: no device");
}

/* The merged pointer: handle 0, which has no states. These calls return the
   SDK's bool (success). */
bool o2n_s2_nmouse_merged(uint64_t *out)
{
    FIRST("nn::hid::GetMergedNmouseHandle: handle 0, with no states");
    if (out) {
        *out = 0;
    }
    return true;
}

/* The standard (USB) mouse's pointer: the same handle 0. */
bool o2n_s2_nmouse_standard(uint64_t *out)
{
    FIRST("nn::hid::GetStandardMouseNmouseHandle: handle 0, with no states");
    if (out) {
        *out = 0;
    }
    return true;
}

/* No controller is behind a handle: the call fails, nothing written. */
bool o2n_s2_nmouse_npad_id(uint32_t *out, uint64_t handle)
{
    (void)out;
    (void)handle;
    FIRST("nn::hid::GetNpadIdType: no controller behind a pointer handle");
    return false;
}

/* No state to give: the call fails, nothing written. */
bool o2n_s2_nmouse_state(void *out, uint64_t handle)
{
    (void)out;
    (void)handle;
    FIRST("nn::hid::GetNmouseState: none");
    return false;
}

bool o2n_s2_nmouse_enable(uint64_t handle, bool on)
{
    (void)handle;
    (void)on;
    FIRST("nn::hid::EnableNmousePointer: no pointer to show");
    return true;
}

bool o2n_s2_nmouse_position(uint64_t handle, int x, int y)
{
    (void)handle;
    (void)x;
    (void)y;
    FIRST("nn::hid::SetNmousePointerPosition: no pointer to move");
    return true;
}

int o2n_s2_nmouse_handles(void *out, int n, uint32_t id)
{
    (void)out;
    (void)n;
    (void)id;
    FIRST("nn::hid::GetNmouseHandles: none");
    return 0;
}

bool o2n_s2_nmouse_types(uint32_t *out, uint64_t handle)
{
    (void)handle;
    FIRST("nn::hid::GetNmouseTypeSet: none");
    if (out) {
        *out = 0;
    }
    return true;
}

bool o2n_s2_nmouse_states(int *count, void *out, int n, uint64_t handle)
{
    (void)out;
    (void)n;
    (void)handle;
    FIRST("nn::hid::GetNmouseStates: none");
    if (count) {
        *count = 0;
    }
    return true;
}

void o2n_s2_nmouse_config(const void *config)
{
    (void)config;
    FIRST("nn::hid::SetNmouseButtonConfig*: no device to configure");
}

/* --- nn::nifm network profile ------------------------------------------------- */

/* The Switch 2 SDK's nn::nifm::GetCurrentNetworkProfile asks IGeneralService
   for command 101, a 0x1b4-byte profile (sf::NetworkProfileDataV2). A
   Switch 1's nifm does not have it: a recent Switch 1 SDK's proxy for that
   interface ends at command 57. A Switch 1 server answers a command it does
   not know with an error (fs) or closes the session (am). The SDK's
   GetCurrentProxySetting calls it. This does what the SDK function does,
   with Switch 1 command 5 in place of 101: GetCurrentNetworkProfile in the
   older 0x17c-byte layout (sf::NetworkProfileDataV1), which a Switch 1 SDK
   asks for and the Switch 2 SDK's proxy still has. The SDK's own converter
   turns that layout into its NetworkProfileDataV2. */
#define NIFM_V1_SIZE 0x17cu
#define NIFM_SLOT_RELEASE 1u
#define NIFM_SLOT_CMD5 7u /* proxy vtable offset 56 */

static O2nS2Nifm g_nifm;

void o2n_s2_nifm_set_sdk(const O2nS2Nifm *sdk)
{
    g_nifm = *sdk;
}

/* The proxy thunk for command 5 loads the profile size and the command ID
   (mov w2, #0x17c; mov w3, #5) before it branches to the request code. */
bool o2n_s2_nifm_is_cmd5(const uint32_t *thunk)
{
    bool size = false, cmd = false;
    for (unsigned i = 0; i < 4; i++) {
        size |= thunk[i] == 0x52802F82u;
        cmd |= thunk[i] == 0x528000A3u;
    }
    return size && cmd;
}

uint32_t o2n_s2_nifm_current_profile(void *out)
{
    typedef uint32_t (*GetFn)(void **);
    typedef uint32_t (*Cmd5Fn)(void *, void *);
    typedef void (*ReleaseFn)(void *);
    typedef void (*ConvertFn)(void *, const void *);
    if (!g_nifm.general_service || !g_nifm.convert_v1) {
        FIRST("nn::nifm::GetCurrentNetworkProfile: the SDK's general service or profile "
              "converter was not found; answered with an error (Switch 1 nifm has no command "
              "101)");
        return O2N_IPC_RC_UNKNOWN_COMMAND;
    }
    void *gs = NULL;
    uint32_t rc = ((GetFn)(uintptr_t)g_nifm.general_service)(&gs);
    if (rc == 0 && gs) {
        void *const *vt = *(void *const *const *)gs;
        if (!o2n_s2_nifm_is_cmd5((const uint32_t *)vt[NIFM_SLOT_CMD5])) {
            FIRST("nn::nifm::GetCurrentNetworkProfile: the proxy's slot 7 is not command 5; "
                  "answered with an error (Switch 1 nifm has no command 101)");
            rc = O2N_IPC_RC_UNKNOWN_COMMAND;
        } else {
            FIRST("nn::nifm::GetCurrentNetworkProfile: sent as Switch 1 IGeneralService "
                  "command 5 (0x17c-byte profile) and converted by the SDK");
            uint64_t buf[(NIFM_V1_SIZE + 7) / 8];
            o2n_memset(buf, 0, sizeof(buf));
            rc = ((Cmd5Fn)vt[NIFM_SLOT_CMD5])(gs, buf);
            if (rc == 0) {
                ((ConvertFn)(uintptr_t)g_nifm.convert_v1)(out, buf);
            }
        }
    }
    if (gs) {
        void *const *vt = *(void *const *const *)gs;
        ((ReleaseFn)vt[NIFM_SLOT_RELEASE])(gs);
    }
    return rc;
}
