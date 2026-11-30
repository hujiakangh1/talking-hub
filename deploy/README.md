# Talking Hub 部署（阶段 1：内测）

一台服务器跑全部服务：网关（从本仓库源码构建）、PostgreSQL、Redis，以及自动申请 HTTPS 证书的 Caddy。

## 1. 准备

- **服务器**：新加坡机房，Ubuntu 24.04，至少 2 核 4 GB 内存、40 GB 硬盘。构建前端时内存需求较高，2 GB 内存可能会构建失败。
- **域名**：例如 `api.你的域名.com`，添加一条 A 记录指向服务器 IP。
- **防火墙**：只开放 22、80、443 端口。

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

编辑 `.env`：`DOMAIN` 填你的域名；三个密码分别用下面的命令各生成一个。

```bash
openssl rand -hex 24
```

## 5. 启动

```bash
docker compose up -d --build
```

第一次构建大约需要 5–10 分钟。启动后访问 `https://你的域名` 应该能看到页面。

## 6. 初始化

创建管理员，设置站点名称和 20% 加价（所有分组的价格倍率为 1.2）：

```bash
BASE_URL=https://你的域名 ADMIN_USER=admin ./bootstrap.sh
```

脚本会提示输入管理员密码。如果站点还没初始化，它会用这个密码创建管理员。重复运行是安全的。

## 7. 在管理后台完成剩余配置

1. **渠道**：渠道管理 → 添加渠道，分别添加 DeepSeek、OpenAI、Anthropic、Google Gemini，填入各家官方 API Key。
2. **价格**：模型价格页检查每个上架模型都有价格。没有内置价格的模型（比如较新的型号）要按官方价手动填写；没有价格的模型默认无法调用。
3. **支付**：Stripe 账号开通后，在支付设置里填 Secret Key 和 Webhook 签名密钥，Webhook 地址填 `https://你的域名/api/stripe/webhook`。

## 更新

```bash
git pull
```

```bash
docker compose up -d --build
```

## 备份

数据都在 `deploy/data/` 下。至少每天备份一次 PostgreSQL：

```bash
docker compose exec -T postgres pg_dump -U talkinghub talkinghub | gzip > backup-$(date +%F).sql.gz
```
