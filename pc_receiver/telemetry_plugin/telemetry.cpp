#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <array>
#include <cstddef>
#include <cstring>
#include <limits>
#include <scssdk_telemetry.h>
#include <eurotrucks2/scssdk_eut2.h>
#include <common/scssdk_telemetry_common_configs.h>
#include <common/scssdk_telemetry_truck_common_channels.h>

namespace {
enum Field {
    speed, rpm, gear, fuel, capacity, coolant, engine, parking, left, right,
    low_beam, high_beam, cruise, engine_wear, transmission_wear, cabin_wear,
    chassis_wear, wheel_wear, trailer_connected, trailer_body, trailer_chassis,
    trailer_wheels, navigation_distance, navigation_time, navigation_limit,
    effective_steering, input_steering, displayed_gear, brake, vertical_accel,
    transmission_mode, field_count
};

enum State : DWORD { paused = 1, live = 2 };

struct Snapshot {
    volatile LONG sequence;
    DWORD version;
    DWORD state;
    DWORD reserved;
    ULONGLONG tick_ms;
    std::array<double, field_count> values;
};

static_assert(offsetof(Snapshot, values) == 24 && sizeof(Snapshot) == 272);
constexpr auto missing = std::numeric_limits<double>::quiet_NaN();
HANDLE mapping = nullptr;
Snapshot *shared = nullptr;
State state = paused;
ULONGLONG last_publish = 0;
std::array<double, field_count> values;

struct Channel {
    const char *name;
    scs_value_type_t type;
    Field field;
};

constexpr Channel channels[] = {
    {SCS_TELEMETRY_TRUCK_CHANNEL_speed, SCS_VALUE_TYPE_float, speed},
    {SCS_TELEMETRY_TRUCK_CHANNEL_engine_rpm, SCS_VALUE_TYPE_float, rpm},
    {SCS_TELEMETRY_TRUCK_CHANNEL_engine_gear, SCS_VALUE_TYPE_s32, gear},
    {SCS_TELEMETRY_TRUCK_CHANNEL_fuel, SCS_VALUE_TYPE_float, fuel},
    {SCS_TELEMETRY_TRUCK_CHANNEL_water_temperature, SCS_VALUE_TYPE_float, coolant},
    {SCS_TELEMETRY_TRUCK_CHANNEL_engine_enabled, SCS_VALUE_TYPE_bool, engine},
    {SCS_TELEMETRY_TRUCK_CHANNEL_parking_brake, SCS_VALUE_TYPE_bool, parking},
    {SCS_TELEMETRY_TRUCK_CHANNEL_lblinker, SCS_VALUE_TYPE_bool, left},
    {SCS_TELEMETRY_TRUCK_CHANNEL_rblinker, SCS_VALUE_TYPE_bool, right},
    {SCS_TELEMETRY_TRUCK_CHANNEL_light_low_beam, SCS_VALUE_TYPE_bool, low_beam},
    {SCS_TELEMETRY_TRUCK_CHANNEL_light_high_beam, SCS_VALUE_TYPE_bool, high_beam},
    {SCS_TELEMETRY_TRUCK_CHANNEL_cruise_control, SCS_VALUE_TYPE_float, cruise},
    {SCS_TELEMETRY_TRUCK_CHANNEL_wear_engine, SCS_VALUE_TYPE_float, engine_wear},
    {SCS_TELEMETRY_TRUCK_CHANNEL_wear_transmission, SCS_VALUE_TYPE_float, transmission_wear},
    {SCS_TELEMETRY_TRUCK_CHANNEL_wear_cabin, SCS_VALUE_TYPE_float, cabin_wear},
    {SCS_TELEMETRY_TRUCK_CHANNEL_wear_chassis, SCS_VALUE_TYPE_float, chassis_wear},
    {SCS_TELEMETRY_TRUCK_CHANNEL_wear_wheels, SCS_VALUE_TYPE_float, wheel_wear},
    {"trailer.0.connected", SCS_VALUE_TYPE_bool, trailer_connected},
    {"trailer.0.wear.body", SCS_VALUE_TYPE_float, trailer_body},
    {"trailer.0.wear.chassis", SCS_VALUE_TYPE_float, trailer_chassis},
    {"trailer.0.wear.wheels", SCS_VALUE_TYPE_float, trailer_wheels},
    {SCS_TELEMETRY_TRUCK_CHANNEL_navigation_distance, SCS_VALUE_TYPE_float, navigation_distance},
    {SCS_TELEMETRY_TRUCK_CHANNEL_navigation_time, SCS_VALUE_TYPE_float, navigation_time},
    {SCS_TELEMETRY_TRUCK_CHANNEL_navigation_speed_limit, SCS_VALUE_TYPE_float, navigation_limit},
    {SCS_TELEMETRY_TRUCK_CHANNEL_effective_steering, SCS_VALUE_TYPE_float, effective_steering},
    {SCS_TELEMETRY_TRUCK_CHANNEL_input_steering, SCS_VALUE_TYPE_float, input_steering},
    {SCS_TELEMETRY_TRUCK_CHANNEL_displayed_gear, SCS_VALUE_TYPE_s32, displayed_gear},
    {SCS_TELEMETRY_TRUCK_CHANNEL_effective_brake, SCS_VALUE_TYPE_float, brake},
    {SCS_TELEMETRY_TRUCK_CHANNEL_local_linear_acceleration, SCS_VALUE_TYPE_fvector, vertical_accel},
};

void publish() {
    last_publish = GetTickCount64();
    InterlockedIncrement(&shared->sequence);
    shared->version = 3;
    shared->state = state;
    shared->tick_ms = last_publish;
    shared->values = values;
    InterlockedIncrement(&shared->sequence);
}

void close_mapping() {
    if (shared) UnmapViewOfFile(shared);
    if (mapping) CloseHandle(mapping);
    shared = nullptr;
    mapping = nullptr;
}

SCSAPI_VOID receive_channel(scs_string_t, scs_u32_t, const scs_value_t *value, scs_context_t context) {
    const auto &channel = *static_cast<const Channel *>(context);
    auto &slot = values[channel.field];
    slot = missing;
    if (!value || value->type != channel.type) return;
    switch (value->type) {
        case SCS_VALUE_TYPE_float: slot = value->value_float.value; break;
        case SCS_VALUE_TYPE_s32: slot = value->value_s32.value; break;
        case SCS_VALUE_TYPE_bool: slot = value->value_bool.value ? 1.0 : 0.0; break;
        case SCS_VALUE_TYPE_fvector: slot = value->value_fvector.y; break;
    }
}

SCSAPI_VOID receive_event(scs_event_t event, const void *info, scs_context_t) {
    if (event == SCS_TELEMETRY_EVENT_configuration) {
        const auto &config = *static_cast<const scs_telemetry_configuration_t *>(info);
        if (std::strcmp(config.id, SCS_TELEMETRY_CONFIG_controls) == 0) {
            values[transmission_mode] = missing;
            constexpr const char *modes[] = {SCS_SHIFTER_TYPE_arcade, SCS_SHIFTER_TYPE_automatic,
                                            SCS_SHIFTER_TYPE_manual, SCS_SHIFTER_TYPE_hshifter};
            for (auto attribute = config.attributes; attribute->name; ++attribute) {
                if (std::strcmp(attribute->name, SCS_TELEMETRY_CONFIG_ATTRIBUTE_shifter_type) != 0 ||
                    attribute->value.type != SCS_VALUE_TYPE_string) continue;
                const auto type = attribute->value.value_string.value;
                if (type) for (unsigned i = 0; i < 4; ++i) {
                    if (std::strcmp(type, modes[i]) == 0) values[transmission_mode] = i;
                }
                break;
            }
            return;
        }
        if (std::strcmp(config.id, SCS_TELEMETRY_CONFIG_truck) != 0) return;
        const auto mode = values[transmission_mode];
        values.fill(missing);
        values[transmission_mode] = mode;
        for (auto attribute = config.attributes; attribute->name; ++attribute) {
            if (std::strcmp(attribute->name, SCS_TELEMETRY_CONFIG_ATTRIBUTE_fuel_capacity) == 0 &&
                attribute->value.type == SCS_VALUE_TYPE_float) {
                values[capacity] = attribute->value.value_float.value;
                break;
            }
        }
    } else if (event == SCS_TELEMETRY_EVENT_started) {
        state = live;
    } else if (event == SCS_TELEMETRY_EVENT_paused) {
        state = paused;
        publish();
    } else if ((event == SCS_TELEMETRY_EVENT_frame_end && state == live) ||
               (event == SCS_TELEMETRY_EVENT_frame_start && state == paused)) {
        if (GetTickCount64() - last_publish >= 50) publish();
    }
}
} // namespace

extern "C" __declspec(dllexport) SCSAPI_RESULT scs_telemetry_init(
    scs_u32_t version, const scs_telemetry_init_params_t *parameters) {
    if (version != SCS_TELEMETRY_VERSION_1_01) return SCS_RESULT_unsupported;
    const auto &api = *static_cast<const scs_telemetry_init_params_v101_t *>(parameters);
    if (std::strcmp(api.common.game_id, SCS_GAME_ID_EUT2) != 0) return SCS_RESULT_unsupported;

    mapping = CreateFileMappingW(INVALID_HANDLE_VALUE, nullptr, PAGE_READWRITE, 0,
                                 sizeof(Snapshot), L"Local\\DriveLink.ETS2.Telemetry.3");
    if (!mapping || GetLastError() == ERROR_ALREADY_EXISTS) {
        close_mapping();
        return SCS_RESULT_generic_error;
    }
    shared = static_cast<Snapshot *>(MapViewOfFile(mapping, FILE_MAP_WRITE, 0, 0, sizeof(Snapshot)));
    if (!shared) {
        close_mapping();
        return SCS_RESULT_generic_error;
    }
    values.fill(missing);
    state = paused;
    publish();
    for (const auto event : {SCS_TELEMETRY_EVENT_frame_start, SCS_TELEMETRY_EVENT_frame_end, SCS_TELEMETRY_EVENT_paused,
                             SCS_TELEMETRY_EVENT_started, SCS_TELEMETRY_EVENT_configuration}) {
        if (api.register_for_event(event, receive_event, nullptr) != SCS_RESULT_ok) {
            close_mapping();
            return SCS_RESULT_generic_error;
        }
    }
    const auto flags = SCS_TELEMETRY_CHANNEL_FLAG_each_frame | SCS_TELEMETRY_CHANNEL_FLAG_no_value;
    for (const auto &channel : channels) {
        api.register_for_channel(channel.name, SCS_U32_NIL, channel.type, flags,
                                 receive_channel, const_cast<Channel *>(&channel));
    }
    api.common.log(SCS_LOG_TYPE_message, "DriveLink telemetry bridge ready");
    return SCS_RESULT_ok;
}

extern "C" __declspec(dllexport) SCSAPI_VOID scs_telemetry_shutdown() {
    close_mapping();
}
