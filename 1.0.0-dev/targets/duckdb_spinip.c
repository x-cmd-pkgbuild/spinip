/* spinip 的 **duckdb 入口**（每个 target 一份文件）
 *
 *   LOAD '/path/fd.duckdb_extension';   -- 要 -unsigned
 *   SELECT spinip_site('jsdelivr');      -- "host\tpath\tbody"
 *   SELECT spinip_cidr('104.16.0.0/13'); -- "104.16.0.0/13"
 *   SELECT spinip_classify('104.16.1.1');-- "cloudflare"
 *
 * duckdb 的扩展用**稳定的 C ABI**（duckdb_extension.h）：扩展**不链 libduckdb**，
 * 所有 duckdb_* 调用都走宿主交给我们的 api 结构体。
 * **入口符号由文件名推导** ⇒ 文件名要叫 `fd.duckdb_extension` ⇒ 符号 `fd_init_c_api`。
 *
 * 导出层（`libx_spinip.<ext>`）在**运行时** dlopen —— 本文件不链接它。
 */
#include "duckdb_extension.h"
DUCKDB_EXTENSION_GLOBAL

#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef int64_t (*fn_str)(const char *, size_t, uint8_t *, size_t);

static void *g_lib;
static fn_str p_site, p_cidr, p_classify;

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
    p_site = (fn_str)dlsym(g_lib, "spinip_site_find");
    p_cidr = (fn_str)dlsym(g_lib, "spinip_cidr_parse");
    p_classify = (fn_str)dlsym(g_lib, "spinip_classify_ip");
    if (!p_site || !p_cidr || !p_classify) return -1;
    return 0;
}


/* 原样追加（结构字符用它） */
static void json_raw(char **buf, size_t *len, size_t *cap, const char *s, size_t n) {
    while (*len + n + 1 > *cap) {
        *cap = (*cap ? *cap * 2 : 256);
        *buf = (char *)realloc(*buf, *cap);
    }
    memcpy(*buf + *len, s, n);
    *len += n;
}

/* JSON 字符串转义 */
static void json_escape(char **buf, size_t *len, size_t *cap, const char *s, size_t n) {
    for (size_t i = 0; i < n; i++) {
        char c = s[i];
        const char *esc = NULL;
        char tmp[8];
        switch (c) {
            case '"': esc = "\""; break;
            case '\\': esc = "\\\\"; break;
            case '\n': esc = "\\n"; break;
            case '\r': esc = "\\r"; break;
            case '\t': esc = "\\t"; break;
            default:
                if ((unsigned char)c < 0x20) {
                    snprintf(tmp, sizeof tmp, "\\u%04x", (unsigned char)c);
                    esc = tmp;
                }
                break;
        }
        const char *piece = esc ? esc : &c;
        size_t plen = esc ? strlen(esc) : 1;
        while (*len + plen + 1 > *cap) {
            *cap = (*cap ? *cap * 2 : 256);
            *buf = (char *)realloc(*buf, *cap);
        }
        memcpy(*buf + *len, piece, plen);
        *len += plen;
    }
}

/* 一个「字符串进、字符串出」的导出函数 */
static void duck_one(duckdb_function_info info, duckdb_data_chunk input,
                     duckdb_vector output, fn_str fn, const char *what) {
    (void)info;
    if (layer_ready() != 0) return;
    idx_t n = duckdb_data_chunk_get_size(input);
    if (n == 0) return;
    duckdb_vector pv = duckdb_data_chunk_get_vector(input, 0);
    duckdb_string_t *ps = (duckdb_string_t *)duckdb_vector_get_data(pv);
    uint64_t *valid = duckdb_vector_get_validity(pv);
    for (idx_t row = 0; row < n; row++) {
        if (valid && !duckdb_validity_row_is_valid(valid, row)) continue;
        const char *arg = duckdb_string_t_data(&ps[row]);
        int64_t need = fn(arg, strlen(arg), NULL, 0);
        if (need < 0) continue;
        uint8_t *buf = (uint8_t *)malloc((size_t)need + 1);
        if (!buf) continue;
        int64_t got = fn(arg, strlen(arg), buf, (size_t)need);
        if (got < 0) { free(buf); continue; }
        duckdb_vector_assign_string_element_len(output, row, (const char *)buf, (idx_t)got);
        free(buf);
    }
    (void)what;
}

static void duck_spinip_site(duckdb_function_info info, duckdb_data_chunk input,
                              duckdb_vector output) {
    duck_one(info, input, output, p_site, "site");
}
static void duck_spinip_cidr(duckdb_function_info info, duckdb_data_chunk input,
                              duckdb_vector output) {
    duck_one(info, input, output, p_cidr, "cidr");
}
static void duck_spinip_classify(duckdb_function_info info, duckdb_data_chunk input,
                                 duckdb_vector output) {
    duck_one(info, input, output, p_classify, "classify");
}

/* 注册： */
bool spinip_init_c_api(duckdb_extension_info info, struct duckdb_extension_access *access) {
    duckdb_ext_api_v1 *res =
        (duckdb_ext_api_v1 *)access->get_api(info, DUCKDB_EXTENSION_API_VERSION_STRING);
    if (!res) return false;
    duckdb_ext_api = *res;

    duckdb_database *db = access->get_database(info);
    duckdb_connection conn;
    if (duckdb_connect(*db, &conn) == DuckDBError) {
        access->set_error(info, "connect failed");
        return false;
    }
    if (layer_ready() != 0) {
        access->set_error(info, "fd: 找不到导出层（libx_fd）");
        duckdb_disconnect(&conn);
        return false;
    }

    {
        duckdb_scalar_function fn = duckdb_create_scalar_function();
        duckdb_scalar_function_set_name(fn, "fd_find");
        duckdb_logical_type rt = duckdb_create_logical_type(DUCKDB_TYPE_VARCHAR);
        duckdb_scalar_function_set_return_type(fn, rt);
        for (int i = 0; i < 2; i++) {
            duckdb_logical_type at = duckdb_create_logical_type(DUCKDB_TYPE_VARCHAR);
            duckdb_scalar_function_add_parameter(fn, at);
            duckdb_destroy_logical_type(&at);
        }
        duckdb_destroy_logical_type(&rt);
        duckdb_scalar_function_set_function(fn, duck_spinip_site);
        if (duckdb_register_scalar_function(conn, fn) != DuckDBSuccess) {
            access->set_error(info, "register failed");
            duckdb_destroy_scalar_function(&fn);
            duckdb_disconnect(&conn);
            return false;
        }
        duckdb_destroy_scalar_function(&fn);
    }
    {
        duckdb_scalar_function fn = duckdb_create_scalar_function();
        duckdb_scalar_function_set_name(fn, "fd_find_count");
        duckdb_logical_type rt = duckdb_create_logical_type(DUCKDB_TYPE_VARCHAR);
        duckdb_scalar_function_set_return_type(fn, rt);
        for (int i = 0; i < 2; i++) {
            duckdb_logical_type at = duckdb_create_logical_type(DUCKDB_TYPE_VARCHAR);
            duckdb_scalar_function_add_parameter(fn, at);
            duckdb_destroy_logical_type(&at);
        }
        duckdb_destroy_logical_type(&rt);
        duckdb_scalar_function_set_function(fn, duck_spinip_cidr);
        if (duckdb_register_scalar_function(conn, fn) != DuckDBSuccess) {
            access->set_error(info, "register failed");
            duckdb_destroy_scalar_function(&fn);
            duckdb_disconnect(&conn);
            return false;
        }
        duckdb_destroy_scalar_function(&fn);
    }

    {
        duckdb_scalar_function fn = duckdb_create_scalar_function();
        duckdb_scalar_function_set_name(fn, "spinip_classify");
        duckdb_logical_type rt = duckdb_create_logical_type(DUCKDB_TYPE_VARCHAR);
        duckdb_scalar_function_set_return_type(fn, rt);
        duckdb_logical_type at = duckdb_create_logical_type(DUCKDB_TYPE_VARCHAR);
        duckdb_scalar_function_add_parameter(fn, at);
        duckdb_destroy_logical_type(&at);
        duckdb_destroy_logical_type(&rt);
        duckdb_scalar_function_set_function(fn, duck_spinip_classify);
        if (duckdb_register_scalar_function(conn, fn) != DuckDBSuccess) {
            access->set_error(info, "register failed");
            duckdb_destroy_scalar_function(&fn);
            duckdb_disconnect(&conn);
            return false;
        }
        duckdb_destroy_scalar_function(&fn);
    }

    duckdb_disconnect(&conn);
    return true;
}
