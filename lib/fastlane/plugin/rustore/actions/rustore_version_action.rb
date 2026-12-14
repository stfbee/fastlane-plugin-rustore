require_relative 'rustore_action'
require_relative '../helper/rustore_publication'

module Fastlane
  module Actions
    class RustoreVersionAction < RustoreAction
      def self.description
        "Узнать статус версии RuStore, опубликовать одобренную версию или расширить раскатку"
      end

      def self.return_value
        "Последний подтверждённый статус версии"
      end

      def self.available_options
        credentials + [
          FastlaneCore::ConfigItem.new(key: :version_id,
                                       description: "ID версии в RuStore",
                                       type: Integer,
                                       optional: false),
          FastlaneCore::ConfigItem.new(key: :operation,
                                       description: "Действие с версией: status, publish или rollout",
                                       default_value: "status"),
          FastlaneCore::ConfigItem.new(key: :expected_version_code,
                                       description: "Код версии, обязательный для publish и rollout",
                                       type: Integer,
                                       optional: true),
          partial_value_option
        ]
      end

      def self.run(params)
        reset_version
        Helper::RustorePublication.new(params).run do |status|
          report_version(params[:package_name], params[:version_id], status)
        end
      end
    end
  end
end
