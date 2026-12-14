require 'base64'
require 'date'
require 'faraday'
require 'faraday/multipart'
require 'fastlane_core/ui/ui'
require 'json'
require 'openssl'
require 'tmpdir'

module Fastlane
  UI = FastlaneCore::UI unless Fastlane.const_defined?(:UI)

  module Helper
    class RustoreHelper
      ROLLOUT_PERCENTAGES = [5, 10, 25, 50, 75, 100].freeze

      def self.validate_package(package)
        UI.user_error!("Некорректный package_name") unless package.to_s.match?(/\A[a-zA-Z]\w*(?:\.[a-zA-Z]\w*)+\z/)
      end

      def self.validate_percentage(value)
        unless value.kind_of?(Integer) && ROLLOUT_PERCENTAGES.include?(value)
          UI.user_error!("Укажите partial_value в процентах: #{ROLLOUT_PERCENTAGES.join(', ')}")
        end
      end

      # Shared CI runners also need a concurrency group per package.
      def self.with_package_lock(package)
        path = File.join(Dir.tmpdir, "fastlane-rustore-#{package}.lock")
        File.open(path, File::RDWR | File::CREAT, 0o600) do |lock|
          UI.user_error!("Уже выполняется загрузка для #{package}") unless lock.flock(File::LOCK_EX | File::LOCK_NB)
          yield
        end
      end

      def self.connection
        Faraday.new(url: "https://public-api-m.rustore.ru") do |builder|
          builder.request(:multipart)
          builder.request(:json)
          builder.options.open_timeout = 15
          builder.options.timeout = 30
          builder.adapter(:net_http)
        end
      end

      def self.parse_json(body)
        JSON.parse(body.to_s)
      rescue JSON::ParserError
        nil
      end

      def self.response_body(response, operation)
        data = parse_json(response.body)
        response_error(response, operation, "Некорректный JSON") unless data.kind_of?(Hash)
        unless response.success? && data["code"] == "OK"
          response_error(response, operation, data["message"].kind_of?(String) ? data["message"] : nil)
        end
        body = data["body"]
        response_error(response, operation, "Отсутствуют обязательные поля ответа") if block_given? && !yield(body)
        body
      end

      def self.response_error(response, operation, message)
        request_id = response.headers["x-request-id"].to_s
        request_id = nil unless request_id.match?(/\A[\w.-]{1,128}\z/)
        # Never echo the authentication response or a reflected credential.
        message = "Ошибка авторизации или некорректный ответ" if response.env.url.path == "/public/auth/"
        if message
          token = response.env.request_headers['Public-Token'].to_s
          message = message.gsub(token, '[REDACTED]') unless token.empty?
          message = message.gsub(/[[:cntrl:]]/, ' ').gsub(%r{[a-zA-Z0-9+_/=.-]{40,}}, '[REDACTED]')[0, 400]
          message = '[REDACTED]' if message.match?(/public-token|authorization|jwe|signature|private[_ -]?key/i)
        end
        UI.user_error!(["RuStore #{operation} (HTTP #{response.status})", message, request_id].compact.join(" — "))
      end

      def self.rsa_sign(timestamp, key_id, private_key)
        key = OpenSSL::PKey::RSA.new(Base64.decode64(private_key))
        signature = key.sign(OpenSSL::Digest.new('SHA512'), key_id + timestamp)
        Base64.strict_encode64(signature)
      rescue OpenSSL::OpenSSLError, ArgumentError
        raise FastlaneCore::Interface::FastlaneError.new, "RuStore не удалось подписать запрос. Проверьте закрытый RSA-ключ в Base64", cause: nil
      end

      def self.get_token(key_id:, private_key:)
        timestamp = DateTime.now.iso8601(3)
        signature = rsa_sign(timestamp, key_id, private_key)
        url = "/public/auth/"
        response = connection.post(url) do |req|
          req.body = { keyId: key_id, timestamp: timestamp, signature: signature }
        end

        body = response_body(response, "авторизация") do |value|
          value.kind_of?(Hash) && value["jwe"].kind_of?(String) && !value["jwe"].strip.empty?
        end
        body["jwe"]
      end

      def self.read_changelog(path)
        UI.user_error!("Укажите доступный файл changelog_path") unless File.file?(path) && File.readable?(path)
        changelog = File.read(path, encoding: 'UTF-8')
        UI.user_error!("Для changelog_path нужен текст в UTF-8") unless changelog.valid_encoding?
        UI.user_error!("Файл 'Что нового?' содержит более 5000 символов") if changelog.length > 5000
        changelog
      end

      def self.versions(token, package_name, filter, operation)
        response = connection.get("/public/v1/application/#{package_name}/version") do |req|
          req.headers['Public-Token'] = token
          req.params.update(filter)
        end
        body = response_body(response, operation) do |value|
          value.kind_of?(Hash) && value["content"].kind_of?(Array) && value["content"].all? do |item|
            item.kind_of?(Hash) && item["versionId"].kind_of?(Integer) && item["versionId"].positive?
          end
        end
        body["content"]
      end

      def self.drafts(token, package_name)
        versions(token, package_name, { versionStatuses: 'DRAFT' }, "список черновиков")
      end

      def self.version_status(token, package_name, id)
        versions(token, package_name, { ids: id }, "статус версии #{id}").find { |v| v["versionId"] == id }
      end

      def self.create_draft(token, package_name, metadata)
        existing = drafts(token, package_name)
        unless existing.empty?
          UI.user_error!("У #{package_name} уже есть черновик #{existing.first['versionId']}. Для проверки загруженной версии явно укажите draft_id")
        end
        url = "/public/v1/application/#{package_name}/version"
        begin
          response = connection.post(url) do |req|
            req.headers['Public-Token'] = token
            req.body = metadata
          end
        rescue Faraday::ConnectionFailed, Faraday::TimeoutError
          ids = drafts(token, package_name).map { |v| v["versionId"] }
          message = "RuStore не подтвердил создание черновика для #{package_name}. Найденные ID #{ids.inspect}. Проверьте их перед повторным запуском"
          raise FastlaneCore::Interface::FastlaneError.new, message, cause: nil
        end
        response_body(response, "создание черновика") { |id| id.kind_of?(Integer) && id.positive? }
      end

      def self.upload_app(token, draft_id, file_path, package_name, aab:, hms: false)
        extension = aab ? "aab" : "apk"
        mime = aab ? "application/octet-stream" : "application/vnd.android.package-archive"
        url = "/public/v1/application/#{package_name}/version/#{draft_id}/#{extension}"
        response = File.open(file_path, 'rb') do |file|
          connection.post(url) do |req|
            req.headers['Public-Token'] = token
            req.options.read_timeout = 300
            req.options.write_timeout = 300
            unless aab
              req.params['servicesType'] = hms ? "HMS" : "Unknown"
              req.params['isMainApk'] = !hms
            end
            req.body = { file: Faraday::Multipart::FilePart.new(file, mime, File.basename(file_path)) }
          end
        end
        response_body(response, "загрузка #{hms ? 'HMS APK' : extension} в черновик #{draft_id}")
      end

      def self.poll_version
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 120
        13.times do |attempt|
          remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
          break if remaining <= 0

          sleep([remaining, 10].min) unless attempt.zero?
          yield
        end
      end

      def self.wait_for_version_code(token, package_name, draft_id, expected_code)
        # RuStore can finish processing the file after the upload connection closes.
        poll_version do
          draft = drafts(token, package_name).find { |v| v["versionId"] == draft_id && v["versionStatus"] == "DRAFT" }
          code = Integer(draft&.dig("versionCode").to_s, 10, exception: false)
          next unless code&.positive?

          return draft if expected_code.nil? || code == expected_code

          UI.user_error!("В черновике #{draft_id} versionCode=#{code}, ожидался #{expected_code}")
        end
        UI.user_error!("RuStore не подтвердил versionCode в черновике #{draft_id}. Проверьте его перед повторной загрузкой")
      end

      def self.version_details(token, package_name, version_id)
        response = connection.get("/public/v2/application/#{package_name}/version/#{version_id}") do |req|
          req.headers['Public-Token'] = token
        end
        response_body(response, "чтение версии #{version_id}") do |version|
          version.kind_of?(Hash) && version["versionId"] == version_id && version["versionStatus"].kind_of?(String)
        end
      end

      def self.delete_draft(token, package_name, draft_id)
        draft = version_details(token, package_name, draft_id)
        UI.user_error!("Версия #{draft_id} не является черновиком") unless draft["versionStatus"] == "DRAFT"

        response = connection.delete("/public/v1/application/#{package_name}/version/#{draft_id}") do |req|
          req.headers['Public-Token'] = token
        end
        response_body(response, "удаление черновика #{draft_id}")
      end

      def self.publish_version(token, package_name, id)
        response = connection.post("/public/v1/application/#{package_name}/version/#{id}/publish") do |req|
          req.headers['Public-Token'] = token
        end
        response_body(response, "публикация версии #{id}")
      end

      def self.update_rollout(token, package_name, id, percentage)
        response = connection.post("/public/v1/application/#{package_name}/version/#{id}/publish-settings") do |req|
          req.headers['Public-Token'] = token
          req.body = { partialValue: percentage }
        end
        response_body(response, "изменение процента публикации версии #{id}")
      end

      def self.commit_version(token, draft_id, package_name)
        url = "/public/v1/application/#{package_name}/version/#{draft_id}/commit"
        response = connection.post(url) do |req|
          req.headers['Public-Token'] = token
        end

        response_body(response, "отправка версии #{draft_id} на модерацию")
      end
    end
  end
end
