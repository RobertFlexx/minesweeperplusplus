#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include "libmsnet.h"
static char response[32769];
static void request(char *cmd, const char *expected) {
    assert(ms_send(cmd, (int)strlen(cmd)) == 1);
    int n = 0;
    for (int i = 0; i < 1000 && n == 0; i++) {
        n = ms_poll(response, 32768);
        if (n == 0)
            usleep(10000);
    }
    assert(n > 0);
    response[n] = 0;
    if (!strstr(response, expected)) {
        fprintf(stderr, "Unexpected: %s\n", response);
        assert(0);
    }
}
int main(int argc, char **argv) {
    assert(argc == 2 || argc == 3);
    assert(ms_connect(argv[1], strlen(argv[1])) == 1);
    if (argc == 3) {
        request("login\tbridge_user\tnew-correct-horse-83",
                "auth\tbridge_user\n");
        request("rooms", "daily\tready");
        request("logout", "ok\tSigned out");
        ms_reset();
        puts("Unclean restart recovered the account");
        return 0;
    }
    request("register\tbridge_user\tcorrect-horse-83", "auth\tbridge_user\n");
    assert(strlen(response) == strlen("auth\tbridge_user\n"));
    request("rooms", "daily\tready");
    request("create\tranked\t0\t1", "board\t9\t9\t10");
    request("state", "room\t");
    request("wait\t999999", "version\t");
    request("leave", "ok\tLeft room");
    request("change_password\tcorrect-horse-83\tnew-correct-horse-83",
            "ok\tPassword changed; sign in again");
    request("rooms", "error\tSign in first");
    ms_reset();
    puts("C ABI / HTTP smoke test passed");
    return 0;
}
