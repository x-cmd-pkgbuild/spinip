# spinip CLI —— 生态包（四种格式）

这个目录负责**spinip CLI 的生态包**：deb / rpm / apk / conda 四种格式。

- 清单：`cli/manifest.yml`（版本 → 各平台资产 file + sha256；单一出处是
  `x-cmd-pkg/mneme/examples/spinip/manifest.yml`，这里是副本）
- 打包：`cli/tools/build-all.sh`（一次出四种格式；产物落 `cli/out/`）
- CI：`.github/workflows/cli.yml` —— 构建 → 传 release（tag `spinip-<版本>`）

**分工**：打包只在这里做一次；生态仓（x-cmd/deb、x-cmd/rpm、x-cmd/apk、
x-cmd/conda-pkg）只负责「取产物 → 建索引 → 签名 → 发布」。

```sh
cli/tools/build-all.sh 0.5.0
```
