# frozen_string_literal: true

# name: discourse-feishu-login
# about: 允许用户使用飞书（Feishu）OAuth2 登录到您的 Discourse 论坛。
# version: 0.1.0
# authors: 徐晓伟<xuxiaowei@xuxiaowei.com.cn>
# url: https://cnb.cool/xuxiaowei.com.cn/discourse-feishu-login

require_relative "lib/feishu_login/authenticator"
require_relative "lib/omniauth/strategies/feishu"

register_svg_icon "feishu" if respond_to?(:register_svg_icon)

enabled_site_setting :feishu_login_enabled

auth_provider title_setting: "feishu_login_button_title",
              icon: "feishu",
              authenticator: FeishuLogin::Authenticator.new
