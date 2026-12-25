# spinip CLI —— 生态包（四种格式）

这个目录负责**spinip CLI 的生态包**：deb / rpm / apk / conda 四种格式。

- 清单：`cli/manifest.yml`（版本 → 各平台资产 file + sha256；单一出处是
  `x-cmd-pkg/mneme/examples/spinip/manifest.yml`，这里是副本）
- 打包：`cli/tools/build-all.sh`（一次出五种格式；产物落 `cli/out/`）
- 断言：`cli/test-spec.txt`（命令 → 期望输出；`{{VERSION}}` 占位符）
- 自测：`cli/tools/e2e/packages.sh`（五个生态各一个干净容器：装上、跑起来、逐字断言）
- CI：`.github/workflows/build.yml` —— 造包 → **自测（不过就不发）** → 传 release

**分工**：打包只在这里做一次；生态仓（x-cmd/deb、x-cmd/rpm、x-cmd/apk、
x-cmd/pacman、x-cmd/conda-pkg）只负责「取产物 → 签名 → 建索引 → 收录」。
**包在这里是不签名的** —— 私钥只在有钥匙的生态仓的 CI 里（搬不动）。

```sh
cli/tools/build-all.sh 0.5.0        # 造 + 自测（不过就停）
cli/tools/e2e/packages.sh --pkg spinip --version 0.5.0 \
    --out cli/out --spec cli/test-spec.txt    # 只跑自测
```
