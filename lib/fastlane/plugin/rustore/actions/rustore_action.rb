require 'fastlane/action'
require 'fastlane_core/configuration/config_item'
require "fastlane_core/ui/ui"
require_relative '../helper/rustore_release'

module Fastlane
  module Actions
    module SharedValues
      RUSTORE_VERSION_ID = :RUSTORE_VERSION_ID
      RUSTORE_VERSION_STATUS = :RUSTORE_VERSION_STATUS
    end

    class RustoreAction < Action
      def self.authors
        ["Vladislav Onishchenko"]
      end

      def self.description
        "Rustore fastlane integration plugin"
      end

      def self.run(params)
        reset_version
        Helper::RustoreRelease.new(params).run { |id, status| report_version(params[:package_name], id, status) }
      end

      def self.reset_version
        Actions.lane_context[SharedValues::RUSTORE_VERSION_ID] = nil
        Actions.lane_context[SharedValues::RUSTORE_VERSION_STATUS] = nil
      end

      def self.report_version(package, id, status)
        Actions.lane_context[SharedValues::RUSTORE_VERSION_ID] = id
        Actions.lane_context[SharedValues::RUSTORE_VERSION_STATUS] = status
        UI.message("RuStore #{package}, версия #{id}, статус #{status}")
      end

      def self.output
        [
          ['RUSTORE_VERSION_ID', 'ID версии в RuStore'],
          ['RUSTORE_VERSION_STATUS', 'Последний подтверждённый статус версии']
        ]
      end

      def self.return_value
        "ID версии в RuStore"
      end

      def self.credentials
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
                                       optional: false)
        ]
      end

      def self.partial_value_option
        FastlaneCore::ConfigItem.new(key: :partial_value,
                                     description: "Доля пользователей в процентах (5, 10, 25, 50, 75 или 100)",
                                     type: Integer,
                                     optional: true)
      end

      def self.available_options
        credentials + [
          partial_value_option,
          FastlaneCore::ConfigItem.new(key: :draft_only,
                                       env_name: "RUSTORE_DRAFT_ONLY",
                                       description: "Оставить черновик без отправки на модерацию",
                                       type: Boolean,
                                       default_value: false),
          FastlaneCore::ConfigItem.new(key: :draft_id,
                                       env_name: "RUSTORE_DRAFT_ID",
                                       description: "Продолжить с уже загруженным файлом по ID черновика",
                                       type: Integer,
                                       optional: true),
          FastlaneCore::ConfigItem.new(key: :expected_version_code,
                                       env_name: "RUSTORE_EXPECTED_VERSION_CODE",
                                       description: "Дождаться указанного versionCode в черновике",
                                       type: Integer,
                                       optional: true),
          FastlaneCore::ConfigItem.new(key: :developer_contacts,
                                       description: "Контакты разработчика для версии (email, website, vkCommunity, maxMessenger)",
                                       type: Hash,
                                       optional: true),
          FastlaneCore::ConfigItem.new(key: :publish_type,
                                       env_name: "RUSTORE_PUBLISH_TYPE",
                                       description: "Тип публикации MANUAL, INSTANTLY или DELAYED, обязателен при отправке на модерацию",
                                       optional: true),
          FastlaneCore::ConfigItem.new(key: :publish_date_time,
                                       env_name: "RUSTORE_PUBLISH_DATE_TIME",
                                       description: "Дата публикации DELAYED в ISO 8601 с часовым поясом",
                                       optional: true),
          FastlaneCore::ConfigItem.new(key: :aab,
                                       env_name: "RUSTORE_AAB",
                                       description: "путь до aab",
                                       optional: true),
          FastlaneCore::ConfigItem.new(key: :gms_apk,
                                       env_name: "RUSTORE_GMS_APK",
                                       description: "путь до апк с гуглсервисами",
                                       optional: true),
          FastlaneCore::ConfigItem.new(key: :hms_apk,
                                       env_name: "RUSTORE_HMS_APK",
                                       description: "Дополнительный APK для Huawei Mobile Services",
                                       optional: true),
          FastlaneCore::ConfigItem.new(key: :changelog_path,
                                       env_name: "RUSTORE_CHANGELOG_PATH",
                                       description: "Путь к файлу «Что нового?» в UTF-8, до 5000 символов",
                                       optional: true)
        ]
      end

      def self.is_supported?(platform)
        [:android].include?(platform)
      end
    end
  end
end
