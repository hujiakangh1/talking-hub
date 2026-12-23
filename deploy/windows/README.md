# Windows Server 自动发布

`main` 有新提交时，GitHub Actions（“Windows build” 工作流）构建 exe。Jenkins 每 2 分钟检查一次 `main`，发现新提交后等 GitHub 构建完，下载并校验 exe，替换 Windows 服务里的程序，再检查新版本能否访问。新版本不正常时自动换回旧版本，这次构建显示为失败。

下面的命令都在**以管理员身份运行**的 PowerShell 里执行。

## 1. 准备服务器

安装 Git，并确认 Jenkins 能用（安装后要重启 Jenkins 服务，它才会读到新的 `PATH`）。服务器不需要 Bun 和 Go。

服务器要能访问 `github.com`、`api.github.com` 和 GitHub 存放构建文件的 `*.blob.core.windows.net`。

Windows 版 Jenkins 默认用 `LocalSystem` 账号运行，发布所需的权限足够。用非管理员账号运行时，要给它以下权限（`install.ps1` 仍由管理员运行）：

- 查询、启动和停止 `talking-hub` 服务；
- 修改 `C:\talking-hub\new-api.exe` 和 `C:\talking-hub\releases\`；
- 读取 `C:\talking-hub\data\.env`（发布脚本从里面读取端口）。

## 2. 安装服务

在仓库目录里运行一次：

```powershell
powershell -ExecutionPolicy Bypass -File .\deploy\windows\install.ps1
```

脚本会下载 [WinSW](https://github.com/winsw/winsw)（把 exe 注册成 Windows 服务的工具）并校验文件。服务器访问不了 GitHub 时，在别的电脑下载 v2.12.0 的 `WinSW-x64.exe`，用 `-WinSWPath` 指定它的路径。

安装后的目录：

| 路径 | 内容 |
| --- | --- |
| `C:\talking-hub\new-api.exe` | 正在运行的程序，由 Jenkins 替换 |
| `C:\talking-hub\data\` | `.env` 配置和 SQLite 数据库，发布时不会改动 |
| `C:\talking-hub\logs\` | 日志 |
| `C:\talking-hub\releases\` | 最近 5 个旧版本 |

服务用独立的低权限账号运行，普通用户读不到这个目录。

编辑 `C:\talking-hub\data\.env`，填写数据库等配置。

**这台服务器上已经有在用的网关时**，先停掉旧程序，把原来的 `.env` 复制过来覆盖。用 SQLite 的话，把 `one-api.db`（以及 `one-api.db-wal`、`one-api.db-shm`，如果有）一起复制到 `data\`。`SESSION_SECRET` 要和原来一样。

## 3. 创建只读令牌

1. 在 GitHub 打开 Settings → Developer settings → Personal access tokens → **Fine-grained tokens**，新建一个令牌。
2. Repository access 选 **Only select repositories**，只选 `talking-hub`。
3. Permissions 里把 **Contents** 和 **Actions** 设为 **Read-only**，其他不用选。
4. 在 Jenkins 的“凭据”里新建一个凭据，类型选 **Username with password**：用户名填你的 GitHub 用户名，密码填令牌，**ID 填 `github-talking-hub`**。

令牌会过期，到期前要新建一个并更新 Jenkins 里的凭据，否则发布会失败。

## 4. 创建 Jenkins 任务

1. 新建任务，类型选**流水线（Pipeline）**。不要选“多分支流水线”：它会在这台服务器上运行其他分支和 PR 里的 `Jenkinsfile`。
2. “流水线”里的“定义”选 **Pipeline script from SCM**，SCM 选 **Git**。
3. 仓库地址填 `https://github.com/hujiakangh1/talking-hub.git`。凭据选上一步创建的那个。
4. 分支填 `*/main`。
5. 脚本路径填 `Jenkinsfile`，保存。
6. 点一次**立即构建**。第一次构建会等 GitHub 构建完，然后完成首次发布，并让 Jenkins 开始自动检查新提交。

需要安装 Pipeline、Git、Credentials Binding 和 PowerShell 插件。Jenkins 有多个节点时，把 `Jenkinsfile` 里的 `agent any` 改成这台服务器的标签。

## 日常操作

发布时网关会先等正在进行的请求结束，最多等 20 秒，这段时间不接受新请求。

查看状态和日志：

```powershell
Get-Service talking-hub
```

```powershell
Get-ChildItem C:\talking-hub\logs
```

修改 `.env` 后重启：

```powershell
Restart-Service talking-hub
```

手动换回旧版本（文件名从 `releases\` 里选）：

```powershell
powershell -ExecutionPolicy Bypass -File .\deploy\windows\deploy.ps1 -ExePath C:\talking-hub\releases\文件名.exe
```

注意：

- `main` 有新提交时，Jenkins 会再次发布最新代码。要停在旧版本，先在 Jenkins 里禁用任务。
- GitHub 上构建失败时不会发布，Jenkins 的输出里有构建链接。构建好的 exe 保留 90 天；过期后要重新发布，先在 GitHub 上重新运行那次构建。
- 回滚只换程序，不撤销数据库结构的变更。请另外给数据库做定时备份。
- 新版本 180 秒内没有响应就会回滚。数据库很大、升级较慢时，在 `Jenkinsfile` 的 `deploy.ps1` 后面加 `-HealthTimeoutSeconds 600`。
- `deploy/` 下其他脚本（备份、监控、日报等）是给 Linux 和 Docker 用的，在这里不能运行。
