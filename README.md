# spinip —— 把「站点库 + CIDR / IP 归类」接成能力

> spinip 的 CLI 有五个子命令：`info` / `check` / `test` / `site` / `apply`。
> **能原生导出的**是纯计算那部分：`site`（内置站点库）与 CIDR 解析 / 分组展开 / IP 归类；
> `test`（DoH + 探测）与 `apply`（写 /etc/hosts）要网络与 root ⇒ **不导出**。

> 上游的 `cidr.zig` / `sites.zig` 是 **MIT**，**原样搬过来**，不改一行；
> 导出层（`xpkg.zig`）是我们自己的文件。

## 能力

查内置站点库；解析 CIDR；展开预设分组；把一个 IP 归到某个 CDN 池。

## filetree

```
spinip/
├── README.md
├── build.sh
└── 1.0.0-dev/
    ├── core/            ← **导出层**（Zig；`export fn` 就是 C ABI）
    │   ├── xpkg.zig     ← 我们的导出文件
    │   ├── cidr.zig     ← 上游源码（MIT，原样搬来，不改）
    │   ├── sites.zig    ← 上游源码（MIT，原样搬来，不改）
    │   └── LICENSE.spiniup
    ├── targets/
    │   └── lua_spinip.c ← Lua 入口（require("spinip")）
    ├── test/
    │   ├── lua_spinip.lua
    │   └── run.sh
    └── docs/spinip.md   ← 样例文档（AI 的参考）
```

## 跑通的例子（本机 macOS 实测）

### Lua

```lua
local spinip = require("spinip")

spinip.site("jsdelivr")        -- → "cdn.jsdelivr.net\t/npm/vue@3/dist/vue.global.js\t1"
spinip.cidr("104.16.0.0/13")   -- → "104.16.0.0/13"
spinip.group("cdn")            -- → { "cloudflare", "fastly", "cloudfront", "bunny",
                              --     "gcore", "imperva", "cachefly", "frontdoor" }
spinip.classify("104.16.1.1")  -- → "cloudflare"
```

## 契约（导出层导出的函数）

```c
int64_t spinip_site_find(const char* name, size_t n, uint8_t* out, size_t cap);
int64_t spinip_cidr_parse(const char* text, size_t n, uint8_t* out, size_t cap);
int64_t spinip_cidr_group(const char* name, size_t n, uint8_t* out, size_t cap);  /* NUL 分隔 */
int64_t spinip_classify_ip(const char* ip, size_t n, uint8_t* out, size_t cap);
```

两段式；错误负码；绝不 exit。

## 编与测

```sh
sh build.sh
sh 1.0.0-dev/test/run.sh
```
