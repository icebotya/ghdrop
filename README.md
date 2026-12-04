# ghdrop

把文件拖到快捷方式上，自动推送到 GitHub。

Windows 小工具，纯 PowerShell 脚本，零第三方依赖，不常驻后台。

---

## 它做什么

拖进来的东西按三条规则自动分流：

| 拖入内容 | 去向 | 说明 |
|---|---|---|
| 普通文件 / 普通文件夹 | 私有仓库 `inbox`，按 `年/月` 归档 | 走 Git，保留完整版本历史 |
| 100 MB – 2 GB 的文件 | 上传到 Release 附件 | 仓库里只留一个带 SHA-256 的指针 JSON |
| 含 `.git` 的项目文件夹 | 直接提交并推送该项目 | 相当于「拖一下就 commit & push」 |

超过 2 GB 的文件会被拒绝——这是 GitHub 的硬限制，不是本工具的。

---

## 为什么大文件走 Release

GitHub 单个文件超过 100 MiB 会直接拒收，这是 Git 的存储模型决定的：每个 commit 都保存一份完整快照，大二进制文件改一次就多一整份。

常见做法要么拆分片、要么用 Git LFS。本工具选了第三条：

- **Release 附件**：单文件上限 2 GiB，不限总量、不限带宽，且完全不计入仓库体积
- **仓库里只存指针**：包含文件名、大小、SHA-256、下载地址
- **效果**：clone 仓库依然只有几百 KB，大文件本体在 Release 上

取回：

```powershell
gh release download assets-2026-12 -p demo.zip
```

---

## 安装

```powershell
# 1. 改 config.json 里的 owner / inboxRepo / 路径
# 2. 运行
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

安装脚本会做三件事：建日志目录、克隆 inbox 工作副本、在桌面和「发送到」菜单各放一个快捷方式。

---

## 配置说明

`config.json` 关键字段：

| 字段 | 含义 |
|---|---|
| `owner` / `inboxRepo` | 内容仓库归属 |
| `inboxPath` | 本地常驻工作副本路径（必须是已 clone 的仓库） |
| `thresholds.gitMaxMB` | 超过此值走 Release，默认 100 |
| `thresholds.releaseMaxMB` | 超过此值直接拒绝，默认 2048 |
| `thresholds.maxRepoGB` | 仓库体积红线，默认 5 |
| `blockedNames` | 按文件名拦截，如 `.env`、`id_rsa`、`*.pem` |
| `secretPatterns` | 内容正则，如 `ghp_`、`AKIA`、私钥头 |

---

## 几个实现细节

- **推送前拦截，不是推送后**：大文件一旦进过 commit 历史就永久留在 `.git` 里，清理要重写全史并强推，代价极大。
- **常驻工作副本**：每次重新 clone 要十几秒，常驻一份只做 `pull`，单次操作 1–3 秒。
- **命名互斥体**：连续拖两次会撞 `.git/index.lock`，用 `GhDrop_SingleInstance` 排队，等待上限 2 分钟。
- **每次先 pull --rebase**：多台机器往同一个 inbox 推时避免 non-fast-forward。
- **`http.sslBackend=schannel`**：部分 Windows 环境的 OpenSSL 证书链不完整，用系统证书库可绕开。
- **脚本必须 UTF-8 with BOM**：否则 Windows PowerShell 5.1 会把中文路径解析成乱码。

---

## 已验证场景

| 场景 | 结果 |
|---|---|
| 普通文件拖入 | 归档到 `inbox/年/月/`，提交并推送成功 |
| 120 MB 文件拖入 | 上传 Release，资产名为 `asset-<sha8>.bin`，仓库 `.git` 仅 0.03 MB |
| 3 GB 文件拖入 | 被拦截，提示超过单次推送上限 |
| `.env` 拖入 | 被文件名规则拦截 |
| 含 `ghp_` 的文本拖入 | 被内容规则拦截 |

---

## 已知取舍

- 普通文件夹里若存在超过 100 MB 的文件，整个文件夹会被拒绝——请把大文件单独拖出来走 Release。
- 冲突不自动解决：`pull --rebase` 失败就停下保留现场，交给人处理。
- 不隐藏窗口。失败时必须让人看见原因，这比「静默成功」的假象重要。

---

## License

MIT
