#ifndef ONZOA_USER_H
#define ONZOA_USER_H

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#define ONZOA_MAX_PATH_UNITS 32768U
#define ONZOA_MAX_ARGUMENTS 64U
#define ONZOA_MAX_PAYLOAD_BYTES (256U * 1024U)
#define ONZOA_HEADER_BYTES 12U
#define ONZOA_PROTOCOL_VERSION 3U
#define ONZOA_ENDPOINT_VERSION L"v3"
#define ONZOA_KIND_REQUEST 1U
#define ONZOA_KIND_STDOUT 2U
#define ONZOA_KIND_STDERR 3U
#define ONZOA_KIND_RESULT 4U
#define ONZOA_KIND_ERROR 5U
#define ONZOA_KIND_RUN_ID 6U
#define ONZOA_KIND_UTF8_STDOUT 7U

typedef struct OnzoaUserIdentity {
    WCHAR data_home[ONZOA_MAX_PATH_UNITS];
    WCHAR user_home[ONZOA_MAX_PATH_UNITS];
    WCHAR onzoa_root[ONZOA_MAX_PATH_UNITS];
    WCHAR pipe_name[256];
    WCHAR user_id[17];
} OnzoaUserIdentity;

BOOL onzoa_initialize_identity(OnzoaUserIdentity *identity);
HANDLE onzoa_connect(const OnzoaUserIdentity *identity);
BOOL onzoa_send_request(
    HANDLE pipe,
    const OnzoaUserIdentity *identity,
    int argument_count,
    WCHAR **arguments
);
__declspec(noreturn) void onzoa_receive(HANDLE pipe);
__declspec(noreturn) void onzoa_fail(const char *message, DWORD length);
__declspec(noreturn) void onzoa_fail_last_error(
    const char *message,
    DWORD length,
    DWORD error
);

#define ONZOA_FAIL(message) onzoa_fail((message), (DWORD)(sizeof(message) - 1U))
#define ONZOA_FAIL_LAST_ERROR(message, error) \
    onzoa_fail_last_error((message), (DWORD)(sizeof(message) - 1U), (error))

#endif
