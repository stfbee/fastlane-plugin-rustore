require_relative 'rustore_helper'

module Fastlane
  module Helper
    class RustorePublication
      def initialize(params)
        @params = params
        @package = params[:package_name]
        @id = params[:version_id]
        @code = params[:expected_version_code]
        @operation = params[:operation] || "status"
        @target = params[:partial_value]
        validate_options
      end

      def run(&report)
        @token = RustoreHelper.get_token(key_id: @params[:key_id], private_key: @params[:private_key])
        if @operation == "status"
          status = read_version.fetch("versionStatus")
          yield(status)
          return status
        end

        RustoreHelper.with_package_lock(@package) do
          version = read_version
          yield(version["versionStatus"])
          change(version)
          confirm(&report)
        end
      rescue Faraday::Error => e
        message = "RuStore #{@package}/#{@id}, #{@operation} — #{e.class}. Проверьте статус версии перед повторным запуском"
        raise FastlaneCore::Interface::FastlaneError.new, message, cause: nil
      end

      private

      def validate_options
        RustoreHelper.validate_package(@package)
        require_positive_integer(@id, "version_id")
        UI.user_error!("Допустимые операции: status, publish, rollout") unless %w[status publish rollout].include?(@operation)
        require_positive_integer(@code, "expected_version_code") unless @operation == "status" && @code.nil?
        if @operation == "rollout"
          RustoreHelper.validate_percentage(@target)
        elsif !@target.nil?
          UI.user_error!("Для изменения partial_value укажите operation: 'rollout'")
        end
      end

      def require_positive_integer(value, name)
        UI.user_error!("Укажите положительный #{name}") unless value.kind_of?(Integer) && value.positive?
      end

      def read_version
        version = RustoreHelper.version_status(@token, @package, @id)
        status = version&.dig("versionStatus")
        UI.user_error!("Не удалось получить статус версии #{@id}") unless status.kind_of?(String) && !status.strip.empty?
        if @code && Integer(version["versionCode"].to_s, 10, exception: false) != @code
          UI.user_error!("У версии #{@id} versionCode=#{version['versionCode']}, ожидался #{@code}")
        end
        version
      end

      def change(version)
        if @operation == "publish"
          unless version["publishType"] == "MANUAL" && version["versionStatus"] == "READY_FOR_PUBLICATION"
            UI.user_error!("Для публикации версии #{@id} нужны MANUAL и READY_FOR_PUBLICATION")
          end
          RustoreHelper.publish_version(@token, @package, @id)
        else
          validate_increase(version)
          RustoreHelper.update_rollout(@token, @package, @id, @target)
        end
      rescue Faraday::ConnectionFailed, Faraday::TimeoutError
        UI.important("Ответ RuStore потерян. Проверяю версию #{@id} без повторной отправки")
      end

      def validate_increase(version)
        current = version["partialValue"]
        UI.user_error!("Для изменения доли нужна версия PARTIAL_ACTIVE") unless version["versionStatus"] == "PARTIAL_ACTIVE"
        unless current.kind_of?(Numeric) && current.positive? && current < @target
          UI.user_error!("Долю можно только увеличить. Сейчас #{current}%, запрошено #{@target}%")
        end
      end

      def confirmed?(version)
        status = version.fetch("versionStatus")
        return %w[ACTIVE PARTIAL_ACTIVE].include?(status) if @operation == "publish"
        return status == "ACTIVE" if @target == 100

        status == "PARTIAL_ACTIVE" && version["partialValue"] == @target
      end

      def confirm
        waiting = @operation == "publish" ? "READY_FOR_PUBLICATION" : "PARTIAL_ACTIVE"
        RustoreHelper.poll_version do
          version = read_version
          status = version.fetch("versionStatus")
          yield(status) if status != waiting
          return status if confirmed?(version)

          UI.user_error!("Неожиданный статус версии #{@id}: #{status}") unless status == waiting
        end
        UI.user_error!("RuStore не подтвердил #{@operation} для версии #{@id}. Проверьте статус перед повторным запуском")
      end
    end
  end
end
