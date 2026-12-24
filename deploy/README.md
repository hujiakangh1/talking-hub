# Talking Hub 部署（阶段 1：内测）

一台服务器跑全部服务：网关（从本仓库源码构建）、PostgreSQL、Redis，以及自动申请 HTTPS 证书的 Caddy。

用 Windows Server 和 Jenkins 自动发布时，看 [windows/README.md](windows/README.md)。

## 1. 准备

- **服务器**：新加坡机房，Ubuntu 24.04，至少 2 核 4 GB 内存、40 GB 硬盘。构建前端时内存需求较高，2 GB 内存可能会构建失败。
- **域名**：例如 `api.你的域名.com`，添加一条 A 记录指向服务器 IP。
- **防火墙**：只开放 22、80、443 端口。启动后运行 `harden.sh` 会自动配置，见“安全加固”。

## 2. 安装 Docker

```bash
curl -fsSL https://get.docker.com | sh
```

## 3. 拉取代码

仓库是私有的。在 GitHub 仓库的 Settings → Deploy keys 里添加服务器的 SSH 公钥（只读即可），然后：

```bash
git clone git@github.com:hujiakangh1/talking-hub.git
```

```bash
cd talking-hub/deploy
```

## 4. 填写配置

```bash
cp .env.example .env
```

```bash
chmod 600 .env
```

编辑 `.env`：

- `DOMAIN` 填你的域名；三个密码分别用下面的命令各生成一个。
- 各家 API Key（DeepSeek、OpenAI、Anthropic、Gemini）有哪个填哪个，第 6 步会自动建渠道。
- 新用户赠送额度、充值金额档位、Stripe 密钥可以现在填，也可以以后填好再重新运行第 6 步。
- 公开注册前要填好发信（`SMTP_*`）、防滥用（`EMAIL_VERIFICATION`、`TURNSTILE_*`、`RATE_LIMIT_PER_MINUTE`）和告警邮箱（`ALERT_EMAIL`），见下面“公开注册”和“监控告警”两节。

```bash
openssl rand -hex 24
```

`.env` 里 `bootstrap.py` 专用的配置（Key、Stripe 等）只由脚本读取，不会传进容器。

## 5. 启动

```bash
docker compose up -d --build
```

第一次构建大约需要 5–10 分钟。启动后访问 `https://你的域名` 应该能看到页面。

## 6. 初始化

```bash
./bootstrap.py
```

脚本会提示输入管理员密码（用户名默认 `admin`，可用 `ADMIN_USER=xxx ./bootstrap.py` 指定）。它会：

1. 站点还没初始化时，用这个密码创建管理员；
2. 设置站点名称、Logo（默认用 `web/public/talking-hub-logo.png`，要换成别的图片就在 `.env` 里把 `SITE_LOGO` 设为完整 URL）和服务器地址；
3. 为 `.env` 里填了 Key 的每家厂商建一个渠道，上架这个 Key 能用、且有内置价格的全部模型；没有内置价格的模型会列出来，不上架；
4. 设置新用户赠送额度和充值金额档位（填了才设）；
5. 配置 Stripe（填了才设）；
6. 配置发信、注册邮箱验证、Turnstile 人机验证和请求频率限制（填了才设）；设置各用户等级的加价和频率限制（见“用户分级”）；
7. 开启渠道自动禁用与自动恢复，把渠道通知发到 `ALERT_EMAIL`；
8. 设置邀请奖励（填了才设）；
9. 按 `CONTENT_LANGUAGES` 发布 `content/` 里各语言的页面（见“站点页面”）；
10. 检查所有已上架的模型都有价格，列出没有价格的（这些模型调用会失败）；
11. 检查管理员账号是否开启了两步验证或通行密钥，没开时给出提醒。

重复运行是安全的：设置会重新写一遍，同名渠道已存在就跳过，不会改它的 Key。

## 7. 在管理后台完成剩余配置

1. **没有内置价格的模型**：如果要上架第 6 步列出的模型，先在模型价格页按官方价填好价格，然后在 `.env` 里用 `<厂商>_MODELS` 指定模型列表（例如 `OPENAI_MODELS=gpt-4o,gpt-5`），在后台删掉该渠道后重新运行 `./bootstrap.py`；或者直接在后台编辑渠道的模型列表。
2. **支付**：
   1. 在 Stripe 后台建一个产品，价格设为一次性 1.00 USD，把价格 ID（`price_...`）填到 `STRIPE_PRICE_ID`。用户充值 N 美元就是买 N 份。
   2. Stripe 后台 Developers → Webhooks 添加端点 `https://你的域名/api/stripe/webhook`，监听 `checkout.session.completed`、`checkout.session.async_payment_succeeded`、`checkout.session.async_payment_failed`、`checkout.session.expired` 四个事件，把签名密钥（`whsec_...`）填到 `STRIPE_WEBHOOK_SECRET`。
   3. Secret Key 填到 `STRIPE_API_SECRET`，重新运行 `./bootstrap.py`。
   4. 在管理后台的支付设置里确认合规声明。不确认的话充值入口不会对用户显示。这一步只能由管理员在后台操作。
   5. 先用 Stripe 测试模式（`sk_test_...`）充一笔，确认额度到账，再换成正式密钥。

## 安全加固

服务器上线后运行一次（可以重复运行）。运行前先确认自己能用 SSH 密钥登录：脚本发现没有任何账号配置了密钥时，不会关闭密码登录，以免把所有人锁在外面。

```bash
sudo ./harden.sh
```

它会：

1. **防火墙**（ufw）：只放行 SSH、80、443，SSH 限速。PostgreSQL 和 Redis 本来就不对外暴露。
2. **SSH**：关闭密码登录，只允许密钥登录。运行后不要关掉当前会话，另开一个终端确认还能登录。
3. **fail2ban**：10 分钟内 SSH 登录失败 5 次的 IP 封禁 1 小时。
4. **自动安全更新**：每天自动安装，但不自动重启服务器。需要重启的状态持续超过 7 天时 `status.sh` 会报警，到时运行 `sudo reboot`，所有容器会自动起来。
5. **文件权限**：`.env` 和数据库备份只有 root 能读（备份里有全部用户数据和 Key）。所以 `status.sh`、`restore.sh` 要用 `sudo` 运行。

下面两项已经写在配置里，不用操作：

- Caddy 给所有响应加安全响应头：HSTS（浏览器一年内只用 HTTPS 访问）、禁止其他网站用 iframe 嵌入控制台、`nosniff`、`Referrer-Policy`，并去掉 `Server` 头。
- 所有容器开启 `no-new-privileges`，容器内的进程无法提升权限。

还需要你自己做：

- **管理员开启两步验证**：管理后台左侧菜单 **安全** → **两步验证**。管理员账号被盗就等于所有上游 Key 和用户余额被盗。`bootstrap.py` 每次运行都会检查。开启后脚本不能再用密码登录，改用访问令牌（见“开启 Turnstile 之后再运行脚本”）。
- **控制 docker 组**：在 `docker` 组里的用户等同于 root，只加需要运维的人。

`status.sh` 会检查以上各项，其中防火墙、SSH 和 fail2ban 需要 root 才能检查。按“监控告警”添加的定时任务以 root 运行，有一项不通过就会发告警邮件。

## 公开注册

新用户有赠送额度时，不加防护就会有人用脚本批量注册来领额度。公开注册前在 `.env` 里设置以下几项，然后重新运行 `./bootstrap.py`：

1. **发信**：填 `SMTP_SERVER`、`SMTP_PORT`、`SMTP_ACCOUNT`、`SMTP_PASSWORD`、`SMTP_FROM`。可以用企业邮箱，或 Amazon SES、Resend 等发信服务的 SMTP 接口。
2. **注册邮箱验证**：`EMAIL_VERIFICATION=true`，注册时要输入邮件里的验证码。脚本发现没配发信时会拒绝开启，否则没人能注册。
3. **人机验证**：在 Cloudflare 后台 Turnstile 里添加站点（域名填你的域名），把 Site Key 和 Secret Key 填到 `TURNSTILE_SITE_KEY`、`TURNSTILE_SECRET_KEY`。登录、注册、发送验证码时都会要求通过验证。
4. **频率限制**：`RATE_LIMIT_PER_MINUTE=60` 表示每个用户每分钟最多 60 次模型请求（失败的也算）。
5. **邮箱别名**：`EMAIL_ALIAS_RESTRICTION=true` 会拒绝 `@` 前带 `+` 或 `.` 的邮箱，能挡住一个邮箱注册多个账号，但 `first.last@` 这样的正常邮箱也会被拒，默认不开。

新用户有赠送额度、却既没开邮箱验证也没开 Turnstile 时，脚本会给出提醒。

### 开启 Turnstile 之后再运行脚本

开启 Turnstile 后，用密码登录要先通过人机验证，脚本就无法再用密码登录，需要改用访问令牌：

1. 在管理后台左侧菜单打开 **安全** → **访问令牌**，新建一个令牌，勾选以下权限：**个人资料**（查看、编辑）、**系统设置**（查看、编辑）、**渠道管理**（读取渠道、编辑敏感渠道设置）、**账户安全**（查看，用于检查两步验证）。
2. 运行脚本时带上令牌（不要写进 `.env`）：

```bash
ADMIN_ACCESS_TOKEN=nap_xxx ./bootstrap.py
```

令牌默认 30 天过期，用完可以在同一页面删除。

## 站点页面

关于页、页脚、用户协议、隐私政策和首页的内容放在 `deploy/content/` 下，运行 `./bootstrap.py` 时发布：

| 文件 | 页面 |
| --- | --- |
| `about.md` | 关于 |
| `footer.html` | 页脚（项目署名和协议链接始终保留） |
| `user-agreement.md` | 用户协议，注册页会要求勾选同意 |
| `privacy-policy.md` | 隐私政策 |
| `home.md` | 首页；不建议设置，留空时显示内置的首页 |

没有的文件不会改动对应页面；空文件会清空该页面，恢复内置内容。文件可以是 Markdown、HTML，也可以只写一个 `https://` 网址（以内嵌网页显示）。

`content/` 里有前四个页面的模板（`.example`），复制一份去掉 `.example` 后修改：

```bash
cd content && for f in *.example; do cp -n "$f" "${f%.example}"; done && cd ..
```

模板里的 `{{SITE_NAME}}`、`{{DOMAIN}}`、`{{COMPANY_NAME}}`、`{{CONTACT_EMAIL}}`、`{{EFFECTIVE_DATE}}`、`{{YEAR}}` 由 `.env` 自动填入。其他 `{{...}}` 要你自己改掉，例如隐私政策里的 `{{REQUEST_CONTENT_RETENTION}}`（说明你是否保存请求正文）。还有没填的占位符时，脚本不发布该页面。`<!-- -->` 注释不会发布。

**用户协议和隐私政策只是模板，发布前请由律师根据你的公司、业务和所在地区审阅修改。**

### 多语言（海外用户）

控制台界面跟随用户浏览器的语言，支持中文、英文、日文、法文、俄文、越南文和繁体中文，其他语言默认显示英文，不需要设置。

站点页面在网关里每页只有一份。要同时面向海外用户，在 `.env` 里设 `CONTENT_LANGUAGES=en,zh`。脚本会把英文版（`about.en.md`）和中文版（`about.md`）发布到同一页，英文在前，中间用分隔线隔开。`content/` 里有英文模板（`*.en.md.example`）。英文隐私政策里的 `{{REQUEST_CONTENT_RETENTION}}` 也要用英文填。缺某种语言的文件时，脚本只发布已有的语言，并给出提醒。页脚只有一份，不分语言。

两种语言的用户协议同时发布时，请律师写明两者不一致时以哪个版本为准。充值和余额都以美元计价，英文关于页模板里已经写明。

## 用户分级

用户分三个等级（分组）：普通用户 `default`、`vip` 和 `svip`。每个等级可以有自己的加价和频率限制，在 `.env` 里设置后重新运行 `./bootstrap.py`：

| 设置 | 作用 |
| --- | --- |
| `MARKUP_RATIO` | 普通用户的加价倍率，例如 `1.2` 就是官方价格加 20% |
| `VIP_MARKUP_RATIO`、`SVIP_MARKUP_RATIO` | vip、svip 的加价倍率，例如 `1.1`、`1.05`；留空时和普通用户一样 |
| `VIP_RATE_LIMIT_PER_MINUTE`、`SVIP_RATE_LIMIT_PER_MINUTE` | 每分钟最多请求数；留空时用 `RATE_LIMIT_PER_MINUTE`，`0` 表示不限制 |
| `VIP_TOPUP_USD`、`SVIP_TOPUP_USD` | 累计充值达到这个金额时，日报里会提醒你给该用户升级 |

- **升级方式**：在管理后台左侧菜单 **用户** 里编辑该用户，把分组改成 `vip` 或 `svip`。
- **防止自己选择等级**：网关默认允许所有用户给自己的 API Key 选择 `vip` 分组，等于人人都能拿到 vip 价格。脚本会把可选分组限制为 `default`，vip 和 svip 用户能额外选择自己所在的分组。
- **频率限制**：等级的频率限制只在 `RATE_LIMIT_PER_MINUTE` 不为 0（限流开启）时生效。设置了独立限制的等级，按用户单独计数。
- **上架的模型**：所有渠道对三个等级都开放，各等级可用的模型相同。

## 邀请奖励

在 `.env` 里设置 `INVITER_CREDIT_USD`（邀请人）和 `INVITEE_CREDIT_USD`（被邀请人），重新运行 `./bootstrap.py`。需要先在后台确认合规声明，否则网关会拒绝设置。

网关在被邀请的账号注册成功时立即发放奖励。邮箱验证和 Turnstile 没有都打开时，一个人可以用自己的邀请码注册小号来领奖励，脚本会提醒。邀请人的奖励先进入“邀请额度”，由用户自己划转到余额。

## 监控告警

告警有两路，都发到 `ALERT_EMAIL`：

- **网关内部**：`bootstrap.py` 打开渠道自动禁用。上游 Key 失效或余额用完、请求持续失败时，网关会自动禁用该渠道并发邮件通知；之后每 10 分钟只重新测试被自动禁用的渠道，测试通过就自动恢复并再发一封通知。正常的渠道不会被测试，所以不产生额外费用。
- **服务器和成本**：`monitor.py` 每 5 分钟运行一次 `status.sh` 和成本检查。容器异常、HTTPS 不通、超过一天没有备份、磁盘超过 `DISK_ALERT_PERCENT`、安全检查不通过（见“安全加固”），或出现下面的成本问题时，发告警邮件；问题持续期间每 `ALERT_REPEAT_HOURS` 小时重发一次，恢复后再发一封。邮件直接从服务器用 `.env` 里的 SMTP 发出，网关挂了也能收到。

成本检查：

| 检查 | 默认阈值 |
| --- | --- |
| 上游账户余额低于 `UPSTREAM_BALANCE_ALERT_USD`（同时估算按上周用量还能用几天）。网关每 `CHANNEL_UPDATE_FREQUENCY` 分钟查询一次余额，只有提供余额查询的厂商（如 DeepSeek）有数据；OpenAI、Anthropic、Gemini 不提供余额查询，请在它们的后台设置额度提醒 | 10 美元 |
| 最近 24 小时的额度消耗超过前 7 天日均的 `SPEND_SPIKE_FACTOR` 倍，且不少于 `SPEND_SPIKE_MIN_USD` | 3 倍、20 美元 |
| 单个用户 24 小时内消耗超过 `USER_DAILY_ALERT_USD`，可能是 Key 泄露或程序失控 | 50 美元 |

把阈值设为 `0` 可关闭对应检查。上游余额为 0 时，网关会自动禁用该渠道。

先发一封测试邮件，确认能收到：

```bash
./monitor.py --test
```

然后在 `deploy` 目录下运行下面的命令，添加定时任务（每 5 分钟检查一次，每天早上 8 点发运营日报）：

```bash
printf '%s\n' "*/5 * * * * root cd $(pwd) && ./monitor.py >> /var/log/talking-hub-monitor.log 2>&1" "0 8 * * * root cd $(pwd) && ./report.py >> /var/log/talking-hub-report.log 2>&1" | sudo tee /etc/cron.d/talking-hub
```

服务器时区不是新加坡时间时，把 `0 8` 换成对应的当地时间。

## 运营日报

`report.py` 每天把前一天（新加坡时间）的数据发到 `ALERT_EMAIL`：新注册、活跃用户、充值订单和金额、请求数、额度消耗、估算的上游成本和毛利、用户余额总额，以及每个模型的请求数、消耗和 Token 数。

- **额度消耗**：用户被扣的额度折成美元，包含赠送额度和邀请额度的消耗，所以不等于现金收入；已扣除退款。
- **上游成本**：每个等级的额度消耗除以该等级的加价倍率，再相加，是估算值。日报里有按等级的明细。
- **升级提醒**：设置了 `VIP_TOPUP_USD`、`SVIP_TOPUP_USD` 时，列出累计充值已达到更高等级、但还没升级的用户。
- **充值金额**：用户实际支付的金额。

先看一眼报表，不发邮件：

```bash
./report.py --print
```

查看指定日期：

```bash
./report.py --print 2026-12-01
```

## 运维面板

`monitor.py` 每次运行时都会生成一个只读网页，放在 `https://你的域名/ops/`，手机上也能看。页面每 5 分钟自动刷新，内容包括：

- 告警汇总和成本检查；
- 今天到目前为止的数据，以及昨天的日报；
- `status.sh` 的完整输出。

页面用密码保护，用户名是 `OPS_USER`（默认 `ops`）。设置密码：

```bash
./ops-password.sh
```

脚本只把密码的 bcrypt 哈希写进 `.env`，然后重启 Caddy。没设密码之前，页面谁都打不开。页面里有收入数据，请用至少 12 位的随机密码。

## 模型与价格

`models.py` 检查每个启用的渠道，只报告、不修改：

- **新模型**：厂商新提供、渠道还没上架的模型，分成“已有价格”和“没有价格”两类；
- **下架模型**：渠道上架了、厂商已不再提供的模型，请求会失败；
- **没有价格的模型**：网关会拒绝这些请求；
- **价格不一致**：和官方价格表（后台“上游倍率同步”用的那份，可用 `PRICE_SOURCE_URL` 换成别的）不同的价格。

```bash
./models.py
```

上架已有价格的新模型（指定模型，或全部）：

```bash
./models.py add gpt-4o
```

```bash
./models.py add --all-priced
```

把价格改成官方价格（不指定模型时改全部不一致的）：

```bash
./models.py apply-prices
```

价格按网关内部的倍率比较，不是美元。按次计费的表达式类价格只报告，需要在后台修改。没有价格的新模型请先在后台“模型定价”里设好价格再上架。

每周自动检查，有问题时发邮件到 `ALERT_EMAIL`：在后台给管理员生成一个访问令牌，勾选渠道管理的“查看”“操作”“编辑渠道路由”，以及系统设置的“查看”“编辑”（价格比较要用到），填到 `.env` 的 `MODELS_ACCESS_TOKEN`（只给 `models.py` 用，不影响 `bootstrap.py`）。然后在 `deploy` 目录下运行（每周一 10:17 检查）：

```bash
echo "17 10 * * 1 root cd $(pwd) && ./models.py --mail >> /var/log/talking-hub-models.log 2>&1" | sudo tee -a /etc/cron.d/talking-hub
```

## 容量

`docker-compose.yml` 已经按 4 GB 内存的服务器调好：网关最多 150 个数据库连接，PostgreSQL 最多 200 个连接、1 GB 共享缓存。8 GB 内存的服务器可以把 `.env` 里的 `PG_SHARED_BUFFERS` 和 `PG_EFFECTIVE_CACHE_SIZE` 加倍。改完运行 `docker compose up -d`。

`status.sh` 的 “Database” 一节显示数据库和请求日志的大小。请求日志每个请求一行，增长最快。设置 `REQUEST_LOG_KEEP_DAYS`（建议 365）后，每天备份成功后会删除更早的请求日志，分批删除，不会锁表。删除后，用户看不到更早的使用记录，日报也无法再查那些日期。立即删除一次：

```bash
docker compose run --rm backup prune-request-logs
```

### 压测

`loadtest.py` 通过网关发送一批最小的请求（每个最多 5 个输出 Token），报告成功率、吞吐量和延迟。请求会真实计费，也算在这个 Key 的速率限制里，所以用一个单独的 Key 和最便宜的模型，并先把该用户的每分钟请求上限调高：

```bash
./loadtest.py --key sk-xxx --model gpt-4o-mini --requests 200 --concurrency 20
```

延迟大部分来自上游厂商。网关本身的瓶颈通常先出现在 CPU 和数据库连接上，压测时可以另开一个终端运行 `docker stats` 观察。

## 用户通知

### 余额不足提醒

设置 `LOW_BALANCE_REMINDER_USD` 后运行 `./bootstrap.py`，用户余额第一次低于这个金额时，网关会给用户发一封提醒邮件（需要 SMTP）。用户也可以在个人设置里改成自己的提醒金额或方式。

### 公告

在控制台顶部的公告里发布一条（`--type` 可选 default、ongoing、success、warning、error）：

```bash
./announce.py "周六 02:00-03:00（新加坡时间）维护" --type warning
```

加 `--email` 会同时发给所有有邮箱的正常用户，确认人数后才发送。邮件只用于服务通知（维护、价格或条款变更），推广请用下面的 `recall.py`。查看和删除：

```bash
./announce.py --list
```

```bash
./announce.py --remove 1
```

### 召回沉睡用户

`recall.py` 给超过 `RECALL_INACTIVE_DAYS` 天（默认 30）没有用过 API 的用户发一封邮件，同一用户 `RECALL_REPEAT_DAYS` 天内只发一次。先准备邮件内容：

```bash
cp content/recall-email.txt.example content/recall-email.txt
```

第一行是标题，可以用 `{{SITE_NAME}}`、`{{DOMAIN}}`、`{{USERNAME}}`、`{{BALANCE_USD}}`。默认只列出会发给谁、预览邮件内容，不发送：

```bash
./recall.py
```

确认后发送：

```bash
./recall.py --send
```

每封邮件末尾都会附上退订说明。有人回复退订时，把邮箱加进 `email-optout.txt`（每行一个），以后不会再发。这是推广邮件，发送前请确认符合当地法律，例如新加坡《垃圾邮件控制法》要求标题加 “<ADV>”。

## 日常运维

查看整体状态（容器、HTTPS、最近一次备份、磁盘、安全）。有问题时退出码非 0，可以放进监控：

```bash
sudo ./status.sh
```

### 更新

拉取最新代码、先备份数据库、重新构建，并等待网关恢复健康：

```bash
./update.sh
```

### 备份

`backup` 容器每天 `BACKUP_HOUR` 点（新加坡时间）把 PostgreSQL 导出到 `deploy/backups/`，保留 `BACKUP_KEEP_DAYS` 天，同时清理超过 `LOG_KEEP_DAYS` 天的网关日志。容器日志每个服务最多保留 5 × 20 MB。

立即备份一次：

```bash
docker compose run --rm backup now
```

备份和数据库在同一块硬盘上，硬盘坏了会一起丢，所以要打开异地备份（见下一节）。

每周 `RESTORE_TEST_WEEKDAY`（默认周日）的备份会顺带导入一个临时数据库，确认备份能恢复，然后删掉临时库。这期间需要额外一份数据库大小的磁盘空间。手动做一次：

```bash
docker compose run --rm backup restore-test
```

`status.sh` 会报告恢复测试失败，或超过 8 天没有成功。

### 异地备份

`offsite` 容器每小时把 `deploy/backups/` 里的备份复制到 S3 兼容的对象存储（Cloudflare R2、AWS S3、Backblaze B2 等）。备份在离开服务器前用 `OFFSITE_ENCRYPTION_PASSWORD` 加密，文件名也加密，存储商看不到内容。复制后会逐个校验，并删除超过 `OFFSITE_KEEP_DAYS` 天的远端备份。

以 Cloudflare R2 为例：

1. 在 R2 里建一个存储桶，再建一个只对这个桶有读写权限的 API 令牌，得到 Access Key ID、Secret Access Key 和端点地址。
2. 在 `.env` 里填好 `OFFSITE_*`，并设置 `COMPOSE_PROFILES=offsite`。
3. 生成加密密码填到 `OFFSITE_ENCRYPTION_PASSWORD`，**同时存进密码管理器**：服务器丢了、密码也丢了，异地备份就无法解密。
4. 启动后立即复制一次，确认成功：

```bash
docker compose up -d
```

```bash
docker compose run --rm offsite now
```

`status.sh` 会报告复制失败，或超过 26 小时没有成功。

从异地备份恢复（例如换了新服务器）：先列出备份，下载需要的那个到 `backups/`，再用 `restore.sh` 恢复：

```bash
docker compose run --rm offsite list
```

```bash
docker compose run --rm offsite get talkinghub-2026-12-01_030000.sql.gz
```

### 恢复

先停网关、自动做一次当前数据的备份，再整体替换数据库；导入失败时数据库保持原样：

```bash
sudo ./restore.sh backups/talkinghub-2026-12-01_030000.sql.gz
```

## 修改部署脚本后的检查

改动 `deploy/` 的 PR 会自动运行 GitHub Actions 的 “Deploy scripts” 工作流：

- **Lint**：ShellCheck 检查 Shell 脚本、编译 Python 脚本、校验 `docker-compose.yml`（含 `offsite` profile）；`ci/caddy-test.sh` 启动真实的 Caddy 容器，检查安全响应头、`/ops/` 在设密码前打不开，以及 `ops-password.sh` 设置的密码能用；`ci/status-test.sh` 用假的 docker、ufw、sshd 等命令检查 `status.sh` 能发现各种安全问题。
- **集成测试**：`ci/integration.sh` 从源码构建网关，连真实的 PostgreSQL 和 Redis，用假的邮件服务器和 S3 服务器，依次跑 `bootstrap.py`（含用户分级、中英文页面、重复运行、错误的 Stripe 密钥）、注册验证邮件、`backup.sh` 备份与恢复测试、`offsite.sh` 加密复制与下载、`report.py` 的统计结果（含按等级的成本和升级提醒）、成本告警和运维面板、`monitor.py` 发信；再接一个模拟的 OpenAI 兼容上游，检查 `models.py` 发现新模型、上架和同步价格，`loadtest.py` 通过网关压测，`announce.py` 发布公告和邮件，`recall.py` 的召回、退订和不重复发送，以及请求日志清理。`update.sh`、`restore.sh`、`harden.sh` 依赖 Docker 或真实服务器，不在测试范围内。
- **Windows**：`ci/windows-test.ps1` 在真实的 Windows 上安装服务，检查 `windows/` 里的构建、发布、失败回滚、手动回滚、告警邮件，以及 SQLite、PostgreSQL、MySQL 的备份与恢复；`ci/windows-download-test.ps1` 用模拟的 GitHub 接口检查 `download.ps1`。`Jenkinsfile` 本身不在测试范围内。

本地也可以运行，需要的环境写在 `ci/integration.sh` 开头。
