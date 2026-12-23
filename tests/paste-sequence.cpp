#include "../entry/src/main/cpp/paste_sequence.h"

constexpr bool verify(int fail, int expected, int duration) {
    int order=0, elapsed=0, n=0;
    const int rc=sendPaste(1, 2, [&](int key, bool down){
        order=order*10+(down ? key : key+2);
        return ++n==fail ? -1 : 0;
    }, [&](int ms){elapsed+=ms;});
    return order==expected && elapsed==duration && rc==(fail ? -1 : 0);
}
// Ctrl down, V down, V up, Ctrl up. A failed modifier must not type V.
static_assert(verify(0,1243,56));
static_assert(verify(1,1,0));
static_assert(verify(2,123,32));
static_assert(verify(3,1243,56));
static_assert(verify(4,1243,56));
