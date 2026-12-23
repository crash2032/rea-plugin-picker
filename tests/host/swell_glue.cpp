#include <cstddef>
#include <dlfcn.h>
void *hostSwell(const char *n) { static void *(*f)(const char *); if (!f) *(void **)&f = dlsym(RTLD_DEFAULT, "SWELLAPI_GetFunc"); return f(n); }
extern "C" long SWELLAppMain(int, long, long) { return 0; }
