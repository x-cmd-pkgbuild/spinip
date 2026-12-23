/* spinip 的 **Lua 入口**（每个 target 一份文件）
 *
 *   local spinip = require("spinip")
 *   spinip.site("jsdelivr")        --> "cdn.jsdelivr.net\t/npm/vue@3/...\t1"
 *   spinip.cidr("104.16.0.0/13")   --> "104.16.0.0/13"
 *   spinip.group("cdn")            --> { "cloudflare", "fastly", ... }
 *   spinip.classify("104.16.1.1")  --> "cloudflare"
 *
 * 导出层（`libx_spinip.<ext>`）在**运行时** dlopen —— 本文件不链接它。
 */
#include <lua.h>
#include <lauxlib.h>

#include <dlfcn.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef int64_t (*fn_str)(const char *, size_t, uint8_t *, size_t);

static void *g_lib;
static fn_str p_site_find, p_cidr_parse, p_cidr_group, p_classify_ip;

static const char *lib_ext(void) {
#if defined(__APPLE__)
    return "dylib";
#elif defined(_WIN32)
    return "dll";
#else
    return "so";
#endif
}

static void *try_open(const char *dir) {
    char cand[4096];
    snprintf(cand, sizeof cand, "%s/libx_spinip.%s", dir, lib_ext());
    return dlopen(cand, RTLD_NOW | RTLD_LOCAL);
}

static int layer_ready(void) {
    if (g_lib) return 0;
    const char *env = getenv("XPKG_LIB_DIR");
    if (env && *env) {
        char buf[4096];
        snprintf(buf, sizeof buf, "%s", env);
        for (char *p = buf; p && *p;) {
            char *sep = strchr(p, ':');
            if (sep) *sep = 0;
            if (*p) {
                void *h = try_open(p);
                if (h) { g_lib = h; break; }
            }
            p = sep ? sep + 1 : NULL;
        }
    }
    if (!g_lib) {
        Dl_info info;
        if (dladdr((void *)&layer_ready, &info) && info.dli_fname) {
            char dir[4096];
            snprintf(dir, sizeof dir, "%s", info.dli_fname);
            char *slash = strrchr(dir, '/');
            if (slash) {
                *slash = 0;
                g_lib = try_open(dir);
                if (!g_lib) {
                    char up[4096];
                    snprintf(up, sizeof up, "%s/../lib", dir);
                    g_lib = try_open(up);
                }
            }
        }
    }
    if (!g_lib) return -1;
    p_site_find = (fn_str)dlsym(g_lib, "spinip_site_find");
    p_cidr_parse = (fn_str)dlsym(g_lib, "spinip_cidr_parse");
    p_cidr_group = (fn_str)dlsym(g_lib, "spinip_cidr_group");
    p_classify_ip = (fn_str)dlsym(g_lib, "spinip_classify_ip");
    if (!p_site_find || !p_cidr_parse || !p_cidr_group || !p_classify_ip) return -1;
    return 0;
}

/* 调一个「字符串进、字符串出」的导出函数 ⇒ Lua 字符串 */
static int call_str(lua_State *L, fn_str fn, const char *what) {
    size_t len = 0;
    const char *arg = luaL_checklstring(L, 1, &len);
    int64_t need = fn(arg, len, NULL, 0);
    if (need < 0) {
        return luaL_error(L, "spinip: %s 失败（码 %d）", what, (int)need);
    }
    if (need == 0) {
        lua_pushliteral(L, "");
        return 1;
    }
    uint8_t *buf = (uint8_t *)malloc((size_t)need + 1);
    if (!buf) return luaL_error(L, "spinip: 内存不够");
    int64_t got = fn(arg, len, buf, (size_t)need);
    if (got < 0) {
        free(buf);
        return luaL_error(L, "spinip: %s 失败（码 %d）", what, (int)got);
    }
    lua_pushlstring(L, (const char *)buf, (size_t)got);
    free(buf);
    return 1;
}

static int l_site(lua_State *L) { return call_str(L, p_site_find, "site"); }
static int l_cidr(lua_State *L) { return call_str(L, p_cidr_parse, "cidr"); }
static int l_classify(lua_State *L) { return call_str(L, p_classify_ip, "classify"); }

/* group ⇒ NUL 分隔 ⇒ 表 */
static int l_group(lua_State *L) {
    size_t len = 0;
    const char *arg = luaL_checklstring(L, 1, &len);
    int64_t need = p_cidr_group(arg, len, NULL, 0);
    if (need < 0) return luaL_error(L, "spinip: group 失败（码 %d）", (int)need);
    uint8_t *buf = (uint8_t *)malloc((size_t)need + 1);
    if (!buf) return luaL_error(L, "spinip: 内存不够");
    int64_t got = p_cidr_group(arg, len, buf, (size_t)need);
    if (got < 0) { free(buf); return luaL_error(L, "spinip: group 失败（码 %d）", (int)got); }
    lua_newtable(L);
    int n = 0;
    size_t start = 0;
    for (size_t i = 0; i < (size_t)got; i++) {
        if (buf[i] == 0) {
            lua_pushlstring(L, (const char *)buf + start, i - start);
            lua_rawseti(L, -2, ++n);
            start = i + 1;
        }
    }
    free(buf);
    return 1;
}

static const luaL_Reg funcs[] = {
    {"site", l_site},
    {"cidr", l_cidr},
    {"group", l_group},
    {"classify", l_classify},
    {NULL, NULL},
};

int luaopen_spinip(lua_State *L) {
    if (layer_ready() != 0) {
        return luaL_error(L, "spinip: 找不到导出层（libx_spinip.%s）", lib_ext());
    }
    luaL_newlib(L, funcs);
    return 1;
}
