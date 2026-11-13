# frozen_string_literal: true

module FeishuLogin
  class Authenticator < ::Auth::ManagedAuthenticator
    def name
      "feishu"
    end

    def display_name
      I18n.t("feishu_login.name", default: "飞书")
    end

    def provider_url
      "https://www.feishu.cn"
    end

    def enabled?
      SiteSetting.feishu_login_enabled? &&
        SiteSetting.feishu_login_client_id.present? &&
        SiteSetting.feishu_login_client_secret.present?
    end

    def register_middleware(omniauth)
      omniauth.provider :feishu,
                        setup: lambda { |env|
                          strategy = env["omniauth.strategy"]
                          strategy.options[:client_id] = SiteSetting.feishu_login_client_id
                          strategy.options[:client_secret] =
                            SiteSetting.feishu_login_client_secret
                        }
    end

    # 飞书返回的邮箱是管理员导入的联系方式，未经用户本人实时验证，
    # 因此不能作为已验证邮箱去自动关联已有账号。
    def primary_email_verified?(auth_token)
      false
    end
  end
end
