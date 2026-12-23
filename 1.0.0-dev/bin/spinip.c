/* spinip 的**薄 CLI**（我们自己写的壳）—— 一个包里**一份上游代码**
 *
 *   spinip site <名字>        内置站点库
 *   spinip cidr <a.b.c.d/n>   CIDR 解析
 *   spinip classify <ip>      IP 归类（哪个 CDN 池）
 */
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef int64_t (*fn_str)(const char *, size_t, uint8_t *, size_t);

static int call_one(fn_str fn, const char *arg) {
    int64_t need = fn(arg, strlen(arg), NULL, 0);
    if (need < 0) { fprintf(stderr, "失败（码 %d）\n", (int)need); return 1; }
    if (need == 0) { printf("\n"); return 0; }
    uint8_t *buf = (uint8_t *)malloc((size_t)need + 1);
    if (!buf) return 1;
    int64_t got = fn(arg, strlen(arg), buf, (size_t)need);
    if (got < 0) { free(buf); fprintf(stderr, "失败（码 %d）\n", (int)got); return 1; }
    fwrite(buf, 1, (size_t)got, stdout);
    fputc('\n', stdout);
    free(buf);
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 3) {
        fprintf(stderr, "用法: spinip site <名字> | spinip cidr <cidr> | spinip classify <ip>\n");
        return 2;
    }
    void *lib = dlopen("libx_spinip.dylib", RTLD_NOW | RTLD_LOCAL);
    if (!lib) lib = dlopen("libx_spinip.so", RTLD_NOW | RTLD_LOCAL);
    if (!lib) { fprintf(stderr, "找不到导出层（libx_spinip）\n"); return 1; }
    fn_str p_site = (fn_str)dlsym(lib, "spinip_site_find");
    fn_str p_cidr = (fn_str)dlsym(lib, "spinip_cidr_parse");
    fn_str p_classify = (fn_str)dlsym(lib, "spinip_classify_ip");

    const char *what = argv[1], *arg = argv[2];
    if (!strcmp(what, "site") && p_site) return call_one(p_site, arg);
    if (!strcmp(what, "cidr") && p_cidr) return call_one(p_cidr, arg);
    if (!strcmp(what, "classify") && p_classify) return call_one(p_classify, arg);
    fprintf(stderr, "未知子命令：%s\n", what);
    return 2;
}
