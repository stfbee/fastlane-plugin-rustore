require 'fastlane/action'
require 'fastlane_core/configuration/config_item'
require "fastlane_core/ui/ui"
require_relative '../helper/rustore_helper'

module Fastlane
  module Actions
    class RustoreAction < Action
      def self.authors
        ["Vladislav Onishchenko"]
      end

      def self.description
        "Rustore fastlane integration plugin"
      end

      def self.validated_file(params)
        file = params[:aab] || params[:gms_apk]
        unless file && File.file?(file) && File.readable?(file) && File.size?(file)
          UI.user_error!("Укажите доступный непустой файл aab или gms_apk")
        end

        file
      end

      def self.expected_version_code(params)
        code = params[:expected_version_code]
        return unless code

        UI.user_error!("expected_version_code должен быть положительным и требует draft_only: true") unless params[:draft_only] && code.positive?
        code
      end

      def self.run(params)
        package_name = params[:package_name]
        file = validated_file(params)
        draft_only = params[:draft_only]
        expected_code = expected_version_code(params)
        helper = Helper::RustoreHelper
        token = helper.get_token(key_id: params[:key_id], private_key: params[:private_key])
        draft_id = helper.create_draft(token, package_name, params[:publish_type], params[:changelog_path],
                                       draft_only: draft_only, developer_contacts: params[:developer_contacts])
        UI.message("RuStore: #{package_name}, ID черновика #{draft_id}")
        begin
          helper.upload_app(token, draft_id, file, package_name, aab: !params[:aab].nil?)
        rescue Faraday::ConnectionFailed, Faraday::TimeoutError => e
          raise unless expected_code

          UI.important("Ответ на загрузку потерян (#{e.class}). Проверяю черновик #{draft_id} без повторной загрузки")
        end
        if draft_only
          helper.wait_for_version_code(token, package_name, draft_id, expected_code) if expected_code
          UI.success("Файл загружен в черновик #{draft_id} без отправки на модерацию")
          return draft_id
        end

        sleep(30)
        helper.commit_version(token, draft_id, package_name)
      end

      def self.available_options
        [
          FastlaneCore::ConfigItem.new(key: :package_name,
                                       env_name: "RUSTORE_PACKAGE_NAME",
                                       description: "пакет приложения, например `com.example.example`",
                                       optional: false),
          FastlaneCore::ConfigItem.new(key: :key_id,
                                       env_name: "RUSTORE_KEY_ID",
                                       description: "идентификатор приватного ключа в русторе",
                                       optional: false),
          FastlaneCore::ConfigItem.new(key: :private_key,
                                       env_name: "RUSTORE_PRIVATE_KEY",
                                       description: "приватный ключ в русторе",
                                       sensitive: true,
                                       optional: false),
          FastlaneCore::ConfigItem.new(key: :draft_only,
                                       env_name: "RUSTORE_DRAFT_ONLY",
                                       description: "Загрузить файл в новый черновик без отправки на модерацию",
                                       type: Boolean,
                                       default_value: false),
          FastlaneCore::ConfigItem.new(key: :expected_version_code,
                                       env_name: "RUSTORE_EXPECTED_VERSION_CODE",
                                       description: "Дождаться указанного versionCode в новом черновике",
                                       type: Integer,
                                       optional: true),
          FastlaneCore::ConfigItem.new(key: :developer_contacts,
                                       description: "Контакты разработчика для версии (email, website, vkCommunity, maxMessenger)",
                                       type: Hash,
                                       optional: true),
          FastlaneCore::ConfigItem.new(key: :publish_type,
                                       env_name: "RUSTORE_PUBLISH_TYPE",
                                       description: "Тип публикации (MANUAL, DELAYED, INSTANTLY). По умолчанию - INSTANTLY",
                                       optional: true),
          FastlaneCore::ConfigItem.new(key: :aab,
                                       env_name: "RUSTORE_AAB",
                                       description: "путь до aab",
                                       optional: true),
          FastlaneCore::ConfigItem.new(key: :gms_apk,
                                       env_name: "RUSTORE_GMS_APK",
                                       description: "путь до апк с гуглсервисами",
                                       optional: true),
          FastlaneCore::ConfigItem.new(key: :changelog_path,
                                       env_name: "RUSTORE_CHANGELOG_PATH",
                                       description: "путь до файла .txt с описанием Что нового?",
                                       optional: true)
        ]
      end

      def self.is_supported?(platform)
        [:android].include?(platform)
      end
    end
  end
end
