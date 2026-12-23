//! spinip 的**导出层** —— 把「站点库」与「CIDR / IP 归类」这些**纯计算**的能力
//! 暴露成 C 函数。
//!
//! spinip 的 CLI 有五个子命令（info / check / test / site / apply）：
//!   - `site`（查内置站点库）      ⇒ **能导出**（纯查表）
//!   - CIDR 解析 / 分组展开 / IP 归类 ⇒ **能导出**（纯计算）
//!   - `test`（DoH 解析 + 探测）    ⇒ **不导出**（要网络、要计时）
//!   - `apply`（写 /etc/hosts）     ⇒ **不导出**（要 root）
//!
//! **约定**（mneme#9）：`(ptr,len)` 传字符串 · 两段式输出 · 多值 NUL 分隔 ·
//! 错误负码 · 不 exit。
//!
//! `cidr.zig` / `sites.zig` 是 spinip 上游的源码（MIT，见 LICENSE.spiniup），
//! **原样搬过来**，不改一行；这份文件只做导出。

const std = @import("std");
const cidr = @import("cidr.zig");
const sites = @import("sites.zig");

const ERR_ARG: c_long = -1;
const ERR_INVALID: c_long = -2;

fn slice(ptr: ?[*]const u8, len: usize) []const u8 {
    if (ptr == null or len == 0) return "";
    return ptr.?[0..len];
}

/// 两段式写出：out 为 null ⇒ 只问长度
fn emit(bytes: []const u8, out: ?[*]u8, cap: usize) c_long {
    if (out == null) return @intCast(bytes.len);
    const n = @min(bytes.len, cap);
    @memcpy(out.?[0..n], bytes[0..n]);
    return @intCast(n);
}

/// `spinip_site_find(name)` ⇒ "host\tpath\tbody"
export fn spinip_site_find(
    name_ptr: ?[*]const u8,
    name_len: usize,
    out: ?[*]u8,
    cap: usize,
) c_long {
    const name = slice(name_ptr, name_len);
    const site = sites.find(name) orelse return ERR_INVALID;
    var buf: [512]u8 = undefined;
    const text = std.fmt.bufPrint(
        &buf,
        "{s}\t{s}\t{s}",
        .{ site.host, site.path, if (site.body) "1" else "0" },
    ) catch return ERR_ARG;
    return emit(text, out, cap);
}

/// `spinip_cidr_parse(text)` ⇒ "a.b.c.d/prefix"
export fn spinip_cidr_parse(
    text_ptr: ?[*]const u8,
    text_len: usize,
    out: ?[*]u8,
    cap: usize,
) c_long {
    const text = slice(text_ptr, text_len);
    const c = cidr.parse(text) catch return ERR_INVALID;
    var buf: [64]u8 = undefined;
    var ipbuf: [16]u8 = undefined;
    const ip = cidr.formatIp4(c.base, &ipbuf);
    const text2 = std.fmt.bufPrint(&buf, "{s}/{d}", .{ ip, c.prefix }) catch return ERR_ARG;
    return emit(text2, out, cap);
}

/// `spinip_cidr_group(name)` ⇒ 预设名列表（NUL 分隔）
export fn spinip_cidr_group(
    name_ptr: ?[*]const u8,
    name_len: usize,
    out: ?[*]u8,
    cap: usize,
) c_long {
    const name = slice(name_ptr, name_len);
    var names: [16][]const u8 = undefined;
    var n: usize = 0;
    if (!cidr.expandGroup(name, &names, &n)) return ERR_INVALID;
    var buf: [1024]u8 = undefined;
    var len: usize = 0;
    for (names[0..n]) |one| {
        if (len + one.len + 1 > buf.len) break;
        @memcpy(buf[len..][0..one.len], one);
        len += one.len;
        buf[len] = 0;
        len += 1;
    }
    return emit(buf[0..len], out, cap);
}

/// `spinip_classify_ip(ip)` ⇒ 归类到的预设名（没有则空）
export fn spinip_classify_ip(
    ip_ptr: ?[*]const u8,
    ip_len: usize,
    out: ?[*]u8,
    cap: usize,
) c_long {
    const text = slice(ip_ptr, ip_len);
    const ip = cidr.parseIp4(text) orelse return ERR_INVALID;
    const name = cidr.classifyIp(std.heap.smp_allocator, ip) orelse return 0;
    return emit(name, out, cap);
}
