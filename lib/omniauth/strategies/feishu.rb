# frozen_string_literal: true

require "omniauth-oauth2"
require "faraday"
require "json"
require "uri"

# 飞书（Feishu）OAuth 2.0 登录策略，适用于浏览器网页应用登录。
#
# 流程：
#   1. 跳转授权页 https://accounts.feishu.cn/open-apis/authen/v1/authorize
#      ?client_id=&response_type=code&redirect_uri=&scope=&state=&prompt=consent
#   2. 回调拿到 code，POST https://accounts.feishu.cn/oauth/v3/token 换取
#      user_access_token（JSON body，redirect_uri 需与授权时一致）
#   3. GET https://open.feishu.cn/open-apis/authen/v1/user_info
#      （Authorization: Bearer <user_access_token>）
#   4. 用 union_id（没有时用 open_id）建立/关联 Discourse 账号
#
# Docs:
#   https://open.feishu.cn/document/common-capabilities/sso/api/obtain-oauth-code
#   https://open.feishu.cn/document/uAjLw4CM/ukTMukTMukTM/authentication-management/access-token/get-user-access-token-v3
#   https://open.feishu.cn/document/uAjLw4CM/ukTMukTMukTM/reference/authen-v1/user_info/get
class OmniAuth::Strategies::Feishu < ::OmniAuth::Strategies::OAuth2
  option :name, "feishu"

  AUTHORIZE_URL = "https://accounts.feishu.cn/open-apis/authen/v1/authorize"
  TOKEN_URL = "https://accounts.feishu.cn/oauth/v3/token"
  USERINFO_URL = "https://open.feishu.cn/open-apis/authen/v1/user_info"

  def client
    ::OAuth2::Client.new(
      options.client_id,
      options.client_secret,
      site: "https://accounts.feishu.cn",
      authorize_url: AUTHORIZE_URL,
      token_url: "/oauth/v3/token",
    )
  end

  def request_phase
    # authorize_params 会生成并保存 state，只能调用一次
    params = authorize_params.dup
    params[:client_id] = options.client_id
    params[:redirect_uri] = callback_url
    params[:response_type] = "code"
    params[:prompt] = "consent"
    # 最小权限：没有配置 scope 时不传该参数
    params.delete(:scope) if feishu_scope.empty?

    query = URI.encode_www_form(params).gsub("+", "%20")
    redirect "#{AUTHORIZE_URL}?#{query}"
  end

  def authorize_params
    super.tap do |params|
      params[:client_id] = options.client_id
      params[:scope] = feishu_scope
    end
  end

  def build_access_token
    code = request.params["code"].to_s
    raise CallbackError.new(:missing_code, "Missing Feishu authorization code") if code.blank?

    response = http.post("/oauth/v3/token") do |req|
      req.headers["Content-Type"] = "application/json"
      req.body = {
        grant_type: "authorization_code",
        client_id: options.client_id,
        client_secret: options.client_secret,
        code: code,
        redirect_uri: callback_url,
      }.to_json
    end
    data = parse_json(response.body)

    unless response.success? && data["code"].to_i.zero? && data["access_token"].present?
      message =
        data["error_description"].presence ||
          data["error"].presence ||
          data["msg"].presence ||
          "Feishu token request failed"
      log_warn("token request failed: status=#{response.status} code=#{data["code"]} #{message}")
      raise CallbackError.new(:feishu_token_error, message)
    end

    ::OAuth2::AccessToken.from_hash(
      client,
      access_token: data["access_token"],
      refresh_token: data["refresh_token"],
      expires_in: data["expires_in"],
    )
  rescue Faraday::Error => e
    log_warn("token request error: #{e.class}: #{e.message}")
    raise CallbackError.new(:feishu_connection_error, e.message)
  end

  uid do
    raw = raw_info
    raw["union_id"].presence || raw["open_id"]
  end

  info do
    raw = raw_info
    name = raw["name"].presence || raw["en_name"]

    {
      nickname: name,
      name: name,
      image: raw["avatar_url"].presence || raw["avatar_middle"],
      email: raw["email"].presence || raw["enterprise_email"].presence,
    }
  end

  extra do
    raw = raw_info
    { "raw_info" => raw, "tenant_key" => raw["tenant_key"] }
  end

  def raw_info
    return @raw_info if defined?(@raw_info)

    response = api_http.get("/open-apis/authen/v1/user_info") do |req|
      req.headers["Authorization"] = "Bearer #{access_token.token}"
    end
    data = parse_json(response.body)
    info = data["data"]

    if response.success? && data["code"].to_i.zero? && info.is_a?(Hash) &&
         (info["union_id"].present? || info["open_id"].present?)
      @raw_info = info
    else
      message = data["msg"].presence || data["error"].presence || "Feishu userinfo request failed"
      log_warn("userinfo failed: status=#{response.status} code=#{data["code"]} #{message}")
      raise CallbackError.new(:feishu_userinfo_error, message)
    end
  rescue Faraday::Error => e
    log_warn("userinfo request error: #{e.class}: #{e.message}")
    raise CallbackError.new(:feishu_connection_error, e.message)
  end

  def callback_url
    full_host + callback_path
  end

  private

  def http
    @http ||=
      Faraday.new("https://accounts.feishu.cn") do |conn|
        conn.options.timeout = 10
        conn.options.open_timeout = 5
      end
  end

  def api_http
    @api_http ||=
      Faraday.new("https://open.feishu.cn") do |conn|
        conn.options.timeout = 10
        conn.options.open_timeout = 5
      end
  end

  # 最小权限：默认不申请任何增量权限，需要邮箱等字段时再配置
  def feishu_scope
    SiteSetting
      .feishu_login_scope
      .to_s
      .split(/\s+/)
      .map(&:strip)
      .reject(&:empty?)
      .uniq
      .join(" ")
  end

  def parse_json(body)
    JSON.parse(body.to_s)
  rescue JSON::ParserError
    {}
  end

  def log_warn(message)
    Rails.logger.warn("[feishu-login] #{message}")
  rescue StandardError
    nil
  end
end
