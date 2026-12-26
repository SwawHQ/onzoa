#include "user.h"
#include <shellapi.h>

static OnzoaUserIdentity onzoa_identity;

__declspec(noreturn) void onzoa_user_cli_main(void)
{
    static WCHAR caller_cwd[ONZOA_MAX_PATH_UNITS];
    DWORD cwd_units = GetCurrentDirectoryW(ONZOA_MAX_PATH_UNITS, caller_cwd);
    int argument_count = 0;
    WCHAR **arguments;
    HANDLE pipe;

    if (cwd_units == 0U || cwd_units >= ONZOA_MAX_PATH_UNITS) {
        ONZOA_FAIL("[ERROR] Cannot capture caller working directory.\r\n");
    }
    if (!onzoa_initialize_identity(&onzoa_identity)) {
        ONZOA_FAIL("[ERROR] User CLI is not installed in OnzoaRoot.\r\n");
    }
    arguments = CommandLineToArgvW(GetCommandLineW(), &argument_count);
    if (arguments == NULL || argument_count < 2 ||
        argument_count - 1 > (int)ONZOA_MAX_ARGUMENTS) {
        if (arguments != NULL) {
            LocalFree(arguments);
        }
        ONZOA_FAIL("[ERROR] A SkillPath is required.\r\n");
    }
    pipe = onzoa_connect(&onzoa_identity);
    if (pipe == INVALID_HANDLE_VALUE) {
        DWORD error = GetLastError();
        LocalFree(arguments);
        ONZOA_FAIL_LAST_ERROR(
            "[ERROR] Cannot connect to the Onzoa Host.",
            error
        );
    }
    if (!onzoa_send_request(
            pipe,
            &onzoa_identity,
            caller_cwd,
            argument_count - 1,
            arguments + 1
        )) {
        LocalFree(arguments);
        CloseHandle(pipe);
        ONZOA_FAIL("[ERROR] Cannot send the Host request.\r\n");
    }
    LocalFree(arguments);
    onzoa_receive(pipe);
}
