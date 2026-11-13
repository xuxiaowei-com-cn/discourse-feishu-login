# Discourse 飞书登录插件

这个插件允许用户使用飞书（Feishu）OAuth 2.0 登录 Discourse。

- 登录入口：`/auth/feishu`
- 回调地址：`https://你的论坛域名/auth/feishu/callback`
- 身份标识：优先使用 `union_id`，没有时使用 `open_id`
- 用户资料：姓名、头像、邮箱（邮箱需要额外权限，且飞书侧未验证）

## 安装

```shell
cd /var/www/discourse/plugins
git clone https://cnb.cool/xuxiaowei.com.cn/discourse-feishu-login.git
```

重启容器：

```shell
docker restart discourse-web-1
```

## 飞书开放平台配置

### 1. 创建应用

1. 登录 [飞书开放平台](https://open.feishu.cn/app)；
2. 创建**企业自建应用**，填写名称、描述等信息并保存。

> 网页登录要求登录用户拥有应用的**使用权限**（应用可用范围），否则换取 token 会报 `20010`。

### 2. 获取 App ID / App Secret

应用详情 → 凭证与基础信息 → 应用凭证：

- **App ID**（形如 `cli_xxx`）
- **App Secret**

### 3. 配置重定向 URL

应用详情 → 开发配置 → 安全设置 → 重定向 URL，添加：

```text
https://你的论坛域名/auth/feishu/callback
```

必须和 Discourse 实际回调地址完全一致，否则授权会报 `20071`。

### 4. 权限（按需，默认无需申请）

- 登录本身**不需要**任何接口权限，`authen/v1/user_info` 的接口权限要求为「无」。
- 插件默认不传 `scope`，即最小权限。
- 需要返回更多字段时，在 开发配置 → 权限管理 → API 权限 开通，并在站点设置 `feishu_login_scope` 中填写对应 scope：

  | 字段 | scope |
  |---|---|
  | 用户邮箱 `email` | `contact:user.email:readonly` |
  | 企业邮箱 `enterprise_email` | `contact:user.employee:readonly` |
  | 手机号 `mobile` | `contact:user.phone:readonly` |
  | 用户 `user_id` | `contact:user.employee_id:readonly` |

  > 授权链接里出现的 scope 必须先在后台开通，否则授权页会报 `20027`。

### 5. 发布应用

应用详情 → 版本管理与发布 → 创建版本并发布，同时确认**可用范围**包含需要登录的成员。

## Discourse 设置

后台 → 插件 → 飞书登录 → 设置（或 后台 → 设置 → 登录与认证）：

| 设置 | 说明 |
|---|---|
| `feishu_login_enabled` | 总开关 |
| `feishu_login_client_id` | 飞书应用 App ID |
| `feishu_login_client_secret` | 飞书应用 App Secret |
| `feishu_login_scope` | 授权 scope，空格分隔多个；默认留空，即最小权限 |
| `feishu_login_button_title` | 登录按钮文字，默认「飞书登录」 |

- 总开关打开，并且 App ID / App Secret 都已填写，登录按钮才会出现。

## 登录流程

```text
点击「飞书登录」
  → https://accounts.feishu.cn/open-apis/authen/v1/authorize
      ?client_id=<App ID>
      &response_type=code
      &redirect_uri=.../auth/feishu/callback
      &state=...
      &prompt=consent
  → 回调 /auth/feishu/callback?code=...
  → POST https://accounts.feishu.cn/oauth/v3/token
      body: {grant_type, client_id, client_secret, code, redirect_uri}
  → GET https://open.feishu.cn/open-apis/authen/v1/user_info
      Authorization: Bearer <user_access_token>
  → 用 union_id（或 open_id）建立/关联 Discourse 账号
```

## 账号与邮箱

- 飞书返回的 `union_id` 作为首选唯一标识，没有时使用 `open_id`。
- 飞书的邮箱是**管理员导入的联系方式，未经用户本人实时验证**，因此插件不会把它当作已验证邮箱（`primary_email_verified?` 返回 `false`），也不会用它自动关联已有账号。
- 飞书没有返回邮箱时，用户首次登录会进入注册页填写并验证邮箱。

## 常见问题

**登录按钮不显示？**
确认总开关已打开，且 App ID、App Secret 都已填写。

**`20002` The client secret is invalid？**
App Secret 填写错误或不是同一个应用的凭证。

**`20071` redirect URI does not match？**
「安全设置 → 重定向 URL」与实际回调地址不一致（协议、域名、路径都要一致）。

**`20027` 授权页报错？**
授权链接里的 scope 包含应用未开通的权限：先在权限管理开通，或把 `feishu_login_scope` 清空。

**`20010` user does not have permission to use this app？**
登录用户不在应用可用范围内，或应用未发布。

**登录后没有邮箱？**
需要 `contact:user.email:readonly` 权限并在 `feishu_login_scope` 中配置；即使拿到邮箱也不会被视为已验证。

**日志排查**
搜索 `[feishu-login]`，插件会记录 token/userinfo 请求失败的原因（含飞书 `code`）。

## 文档

- [获取授权码](https://open.feishu.cn/document/common-capabilities/sso/api/obtain-oauth-code)
- [获取 user_access_token（v3）](https://open.feishu.cn/document/uAjLw4CM/ukTMukTMukTM/authentication-management/access-token/get-user-access-token-v3)
- [获取用户信息](https://open.feishu.cn/document/uAjLw4CM/ukTMukTMukTM/reference/authen-v1/user_info/get)
- [浏览器网页接入指南](https://open.feishu.cn/document/common-capabilities/sso/web-application-end-user-consent/guide)

## License

[Apache License 2.0](LICENSE)
