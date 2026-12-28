// Main-thread web builds only tick the native frame gate when Dart dispatches.
#include "rendering/FrameRateGate.hpp"

#include <cstdlib>
#include <iostream>

int main(int argc, char** argv) {
    if (argc < 3) return 1;
    thermion::FrameRateGate gate;
    gate.admit(0, 60);
    const int fps = std::atoi(argv[1]);
    int skipped = 0;
    for (int i = 2; i < argc; ++i) {
        if (!gate.admit(std::strtoull(argv[i], nullptr, 10), fps)) ++skipped;
    }
    if (skipped) {
        std::cerr << fps << " FPS: native gate skipped " << skipped
                  << " of " << argc - 2 << " Dart dispatches\n";
        return 1;
    }
}
