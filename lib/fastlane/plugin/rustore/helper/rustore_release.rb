require 'time'
require 'tmpdir'
require_relative 'rustore_helper'

module Fastlane
  module Helper
    class RustoreRelease
      SUBMITTED = %w[AUTO_CHECK TAKEN_FOR_MODERATION MODERATION READY_FOR_PUBLICATION PARTIAL_ACTIVE ACTIVE].freeze
      CONTACT_FIELDS = %w[email website vkCommunity maxMessenger].freeze
      MAX_FILE_SIZE = 5 * (1024**3)
      # Leave enough of the 15 minute token lifetime for a complete polling cycle.
      REFRESH_AFTER = 12 * 60

      def initialize(params)
        @params = params
        @package = params[:package_name]
        @id = params[:draft_id]
        @expected_code = params[:expected_version_code]
        @draft_only = params[:draft_only]
        @file = params[:aab] || params[:gms_apk]
        @hms = params[:hms_apk]
        validate_options
        @metadata = metadata
      end

      def run(&report)
        # Shared CI runners also need a concurrency group per package.
        path = File.join(Dir.tmpdir, "fastlane-rustore-#{@package}.lock")
        File.open(path, File::RDWR | File::CREAT, 0o600) do |lock|
          UI.user_error!("Уже выполняется загрузка для #{@package}") unless lock.flock(File::LOCK_EX | File::LOCK_NB)
          process_version(&report)
        end
      rescue Faraday::Error => e
        location = [@package, @id].compact.join("/")
        message = "RuStore #{location}, #{@operation} — #{e.class}. Проверьте состояние версии перед повторным запуском"
        raise FastlaneCore::Interface::FastlaneError.new, message, cause: nil
      end

      private

      def validate_options
        unless @package.to_s.match?(/\A[a-zA-Z]\w*(?:\.[a-zA-Z]\w*)+\z/)
          UI.user_error!("Некорректный package_name")
        end
        type = @params[:publish_type]
        unless (@draft_only && type.nil?) || %w[MANUAL INSTANTLY DELAYED].include?(type)
          UI.user_error!("Укажите publish_type MANUAL, INSTANTLY или DELAYED")
        end
        validate_publication_date
        if @expected_code && !@expected_code.positive?
          UI.user_error!("expected_version_code должен быть положительным")
        end
        @id ? validate_resume : validate_files
      end

      def validate_publication_date
        value = @params[:publish_date_time]
        unless @params[:publish_type] == 'DELAYED'
          UI.user_error!("publish_date_time доступен только для DELAYED") if value
          return
        end

        unless value.to_s.match?(/\A\d{4}-\d{2}-\d{2}T(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)\z/)
          UI.user_error!("Для DELAYED укажите publish_date_time в формате YYYY-MM-DDTHH:MM:SS+03:00")
        end
        Date.iso8601(value[0, 10])
        seconds = Time.iso8601(value) - Time.now
        UI.user_error!("Для DELAYED укажите дату от 24 часов до 60 дней с момента отправки") unless seconds.between?(86_400, 60 * 86_400)
      rescue ArgumentError
        UI.user_error!("Некорректная дата publish_date_time")
      end

      def validate_resume
        UI.user_error!("Для draft_id нужен положительный ID и expected_version_code") unless @id.positive? && @expected_code
        UI.user_error!("При draft_id не указывайте пути к файлам. Используются уже загруженные файлы") if @file || @hms
      end

      def validate_files
        UI.user_error!("Укажите только один файл aab или gms_apk") if [@params[:aab], @params[:gms_apk]].compact.size > 1
        validate_file(@file, @params[:aab] ? '.aab' : '.apk', 'aab или gms_apk')
        return unless @hms

        validate_file(@hms, '.apk', 'hms_apk')
        UI.user_error!("hms_apk должен отличаться от основного файла") if File.identical?(@file, @hms)
      end

      def validate_file(path, extension, option)
        size = File.size?(path.to_s)
        unless File.extname(path.to_s).downcase == extension && File.file?(path) && File.readable?(path) && size
          UI.user_error!("Укажите доступный непустой файл #{option} с правильным расширением")
        end
        UI.user_error!("Размер файла превышает 5 ГБ") if size > MAX_FILE_SIZE
      end

      def developer_contacts
        return unless @params[:developer_contacts]

        contacts = @params[:developer_contacts].transform_keys(&:to_s)
        if contacts.empty? || contacts.any? { |key, value| !CONTACT_FIELDS.include?(key) || !value.kind_of?(String) || value.strip.empty? }
          UI.user_error!("Проверьте поля developer_contacts")
        end
        contacts
      end

      def metadata
        changelog = RustoreHelper.read_changelog(@params[:changelog_path]) if @params[:changelog_path]
        { 'publishType' => @params[:publish_type], 'publishDateTime' => @params[:publish_date_time],
          'whatsNew' => changelog, 'developerContacts' => developer_contacts }.compact
      end

      def token_for(operation)
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        if !@token || now >= @refresh_at
          @operation = "авторизация"
          @token = RustoreHelper.get_token(key_id: @params[:key_id], private_key: @params[:private_key])
          @refresh_at = now + REFRESH_AFTER
        end
        @operation = operation
        @token
      end

      def process_version
        if @id
          verify_metadata
          yield(@id, 'DRAFT')
        else
          @id = RustoreHelper.create_draft(token_for("создание черновика"), @package, @metadata)
          yield(@id, 'DRAFT')
          upload(token_for("загрузка файла"))
        end

        finish_upload
        return @id if @draft_only

        verify_metadata
        validate_publication_date
        submit(token_for("отправка на модерацию"))
        status = wait_for_submission
        yield(@id, status)
        UI.user_error!("RuStore отклонил отправку версии #{@id} или вернул неожиданный статус #{status}") unless SUBMITTED.include?(status)
        @id
      end

      def finish_upload
        if @expected_code || @hms || !@draft_only
          RustoreHelper.wait_for_version_code(token_for("проверка versionCode"), @package, @id, @expected_code)
        end
        # A matching versionCode only confirms the main package, never the additional APK.
        RustoreHelper.upload_app(token_for("загрузка HMS APK"), @id, @hms, @package, aab: false, hms: true) if @hms
      end

      def verify_metadata
        version = RustoreHelper.version_details(token_for("проверка метаданных"), @package, @id)
        UI.user_error!("Версия #{@id} не является черновиком") unless version["versionStatus"] == "DRAFT"
        @metadata.each do |key, expected|
          actual = version[key]
          next if key == 'publishDateTime' && same_instant?(expected, actual)

          actual = actual.slice(*expected.keys) if key == 'developerContacts' && actual.kind_of?(Hash)
          UI.user_error!("В черновике #{@id} не совпадает поле #{key}") unless expected == actual
        end
      end

      def same_instant?(expected, actual)
        actual.kind_of?(String) && Time.iso8601(expected) == Time.iso8601(actual)
      rescue ArgumentError
        false
      end

      def upload(upload_token)
        RustoreHelper.upload_app(upload_token, @id, @file, @package, aab: !@params[:aab].nil?)
      rescue Faraday::ConnectionFailed, Faraday::TimeoutError
        UI.important("Ответ на загрузку потерян. Проверяю черновик #{@id} без повторной загрузки")
        return if @expected_code

        version = RustoreHelper.version_status(token_for("проверка загрузки"), @package, @id)
        message = "Не удалось подтвердить загрузку в черновик #{@id}. Текущий versionCode=#{version&.dig('versionCode')}. Проверьте версию перед повтором"
        raise FastlaneCore::Interface::FastlaneError.new, message, cause: nil
      end

      def submit(submission_token)
        RustoreHelper.commit_version(submission_token, @id, @package)
      rescue Faraday::ConnectionFailed, Faraday::TimeoutError
        UI.important("Ответ на отправку версии #{@id} потерян. Проверяю статус без повторной отправки")
      end

      def wait_for_submission
        RustoreHelper.poll_version do
          version = RustoreHelper.version_status(token_for("проверка статуса"), @package, @id)
          status = version&.dig('versionStatus')
          return status if status && status != 'DRAFT'
        end
        UI.user_error!("RuStore не подтвердил отправку версии #{@id}. Проверьте её статус перед повторным запуском")
      end
    end
  end
end
