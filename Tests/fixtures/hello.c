#include <windows.h>
#include <stdio.h>
/* Writes its working directory and arguments to ran.txt next to itself, then exits. */
int main(int argc, char **argv) {
    char path[MAX_PATH], cwd[MAX_PATH];
    GetModuleFileNameA(NULL, path, MAX_PATH);
    GetCurrentDirectoryA(MAX_PATH, cwd);
    strcpy(strrchr(path, '\\') + 1, "ran.txt");
    FILE *f = fopen(path, "w");
    if (!f) return 2;
    fprintf(f, "cwd=%s\nargs=%d\n", cwd, argc - 1);
    for (int i = 1; i < argc; i++) fprintf(f, "%s\n", argv[i]);
    fclose(f);
    return 0;
}
