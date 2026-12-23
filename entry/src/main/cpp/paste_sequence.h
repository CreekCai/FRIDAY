#pragma once

// The recipient may process modifier state asynchronously. Keep one paste
// together and release only keys whose DOWN succeeded, in reverse order.
template<class Emit, class Wait>
constexpr int sendPaste(int modifier, int key, Emit emit, Wait wait) {
    int rc = emit(modifier, true);
    if (rc) return rc;
    wait(32);
    rc = emit(key, true);
    if (!rc) {
        wait(12);
        rc = emit(key, false);
        wait(12);
    }
    const int release = emit(modifier, false);
    return rc ? rc : release;
}
