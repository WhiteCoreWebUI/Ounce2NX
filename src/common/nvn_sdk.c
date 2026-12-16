#include "o2n/nvn_fmt.h"

#include "o2n/util.h"

static const struct {
    uint8_t id[32];
    int32_t minor;
    uint32_t chat_room_bytes;
} sdk_versions[] = {
#include "../../games/mario-kart-world/versions/917504/nvn_sdk.inc"
};

int32_t o2n_nvn_sdk_api_minor(const uint8_t sdk_id[32])
{
    for (size_t i = 0; i < O2N_ARRAY_SIZE(sdk_versions); ++i) {
        if (o2n_memcmp(sdk_id, sdk_versions[i].id, sizeof(sdk_versions[i].id)) == 0) {
            return sdk_versions[i].minor;
        }
    }
    return O2N_NVN_API_MINOR_DEFAULT;
}

uint32_t o2n_sdk_chat_room_bytes(const uint8_t sdk_id[32])
{
    for (size_t i = 0; i < O2N_ARRAY_SIZE(sdk_versions); ++i) {
        if (o2n_memcmp(sdk_id, sdk_versions[i].id, sizeof(sdk_versions[i].id)) == 0) {
            return sdk_versions[i].chat_room_bytes;
        }
    }
    return 0;
}
