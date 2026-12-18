#include <stdio.h>
#include <windows.h>

int main(void)
{
    USHORT process, native;
    unsigned int value;

    if (!IsWow64Process2(GetCurrentProcess(), &process, &native) ||
        process || native != IMAGE_FILE_MACHINE_AMD64)
    {
        fputs("Expected a native x64 Wine runtime\n", stderr);
        return 1;
    }

    __asm__ volatile("movl $41, %0\n\t"
                     ".byte 0x0f, 0x1f, 0xc1\n\t"
                     "incl %0" : "=a"(value) : : "cc");
    if (value != 42) return 1;
    puts("x64 multi-byte NOP passed");
    return 0;
}
