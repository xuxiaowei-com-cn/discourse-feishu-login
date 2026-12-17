# frozen_string_literal: true

require "omniauth-oauth2"
require "json"
require "net/http"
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

    response =
      http_post(
        TOKEN_URL,
        headers: { "Content-Type" => "application/json" },
        body: {
          grant_type: "authorization_code",
          client_id: options.client_id,
          client_secret: options.client_secret,
          code: code,
          redirect_uri: callback_url,
        }.to_json,
      )
    data = parse_json(response.body)

    unless response.is_a?(Net::HTTPSuccess) && data["code"].to_i.zero? &&
             data["access_token"].present?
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
  rescue FinalDestination::RequestError => e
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

    response =
      http_get(USERINFO_URL, headers: { "Authorization" => "Bearer #{access_token.token}" })
    data = parse_json(response.body)
    info = data["data"]

    if response.is_a?(Net::HTTPSuccess) && data["code"].to_i.zero? && info.is_a?(Hash) &&
         (info["union_id"].present? || info["open_id"].present?)
      @raw_info = info
    else
      message = data["msg"].presence || data["error"].presence || "Feishu userinfo request failed"
      log_warn("userinfo failed: status=#{response.status} code=#{data["code"]} #{message}")
      raise CallbackError.new(:feishu_userinfo_error, message)
    end
  rescue FinalDestination::RequestError => e
    log_warn("userinfo request error: #{e.class}: #{e.message}")
    raise CallbackError.new(:feishu_connection_error, e.message)
  end

  def callback_url
    full_host + callback_path
  end

  private

  def http_get(url, headers: {})
    uri = URI(url)
    request = FinalDestination::HTTP::Get.new(uri)
    headers.each { |name, value| request[name] = value }
    perform_request(uri, request)
  end

  def http_post(url, headers: {}, body:)
    uri = URI(url)
    request = FinalDestination::HTTP::Post.new(uri)
    headers.each { |name, value| request[name] = value }
    request.body = body
    perform_request(uri, request)
  end

  def perform_request(uri, request)
    FinalDestination::HTTP.start(
      uri.hostname,
      uri.port,
      use_ssl: uri.scheme == "https",
      open_timeout: 5,
      read_timeout: 10,
      write_timeout: 10,
    ) { |http| http.request(request) }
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
