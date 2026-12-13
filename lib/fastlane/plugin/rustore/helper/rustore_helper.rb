require 'base64'
require 'date'
require 'faraday'
require 'faraday/follow_redirects'
require 'faraday/multipart'
require 'fastlane_core/ui/ui'
require 'openssl'

module Fastlane
  UI = FastlaneCore::UI unless Fastlane.const_defined?(:UI)

  module Helper
    class RustoreHelper
      def self.connection
        Faraday.new(url: "https://public-api-m.rustore.ru") do |builder|
          builder.request(:multipart)
          builder.request(:json)
          builder.request(:url_encoded)
          builder.response(:json, content_type: /\bjson$/)
          builder.response(:follow_redirects)
          builder.adapter(:net_http)
        end
      end

      def self.response_body(response, operation)
        data = response.body
        return data["body"] if response.success? && data.kind_of?(Hash) && data["code"] == "OK"

        message = data["message"] if data.kind_of?(Hash)
        request_id = response.headers["x-request-id"]
        details = ["RuStore #{operation} (HTTP #{response.status})", message, request_id].compact.join(" — ")
        UI.user_error!(details)
      end

      def self.rsa_sign(timestamp, key_id, private_key)
        key = OpenSSL::PKey::RSA.new(Base64.decode64(private_key))
        signature = key.sign(OpenSSL::Digest.new('SHA512'), key_id + timestamp)
        Base64.strict_encode64(signature)
      end

      def self.get_token(key_id:, private_key:)
        timestamp = DateTime.now.iso8601(3)
        signature = rsa_sign(timestamp, key_id, private_key)
        url = "/public/auth/"
        response = connection.post(url) do |req|
          req.body = { keyId: key_id, timestamp: timestamp, signature: signature }
        end

        body = response_body(response, "авторизация")
        token = body["jwe"] if body.kind_of?(Hash)
        UI.user_error!("RuStore не вернул токен") unless token.kind_of?(String) && !token.empty?
        token
      end

      def self.read_changelog(path)
        changelog = File.read(path)
        UI.user_error!("Файл 'Что нового?' содержит более 500 символов") if changelog.length > 500
        changelog
      end

      def self.drafts(token, package_name)
        response = connection.get("/public/v1/application/#{package_name}/version") do |req|
          req.headers['Public-Token'] = token
          req.params['versionStatuses'] = 'DRAFT'
        end
        body = response_body(response, "список черновиков")
        drafts = body["content"] if body.kind_of?(Hash)
        UI.user_error!("RuStore не вернул список черновиков") unless drafts.kind_of?(Array)
        drafts
      end

      def self.create_draft(token, package_name, publish_type, changelog_path, draft_only: false, developer_contacts: nil)
        if draft_only && !drafts(token, package_name).empty?
          UI.user_error!("У #{package_name} уже есть черновик")
        end

        changelog = read_changelog(changelog_path) if changelog_path
        url = "/public/v1/application/#{package_name}/version"
        response = connection.post(url) do |req|
          req.headers['Public-Token'] = token
          req.body = { publishType: publish_type, whatsNew: changelog, developerContacts: developer_contacts }.compact
        end

        existing = existing_draft_id(response.body) unless draft_only
        return existing if existing

        id = response_body(response, "создание черновика")
        UI.user_error!("RuStore не вернул корректный ID черновика") unless id.kind_of?(Integer) && id.positive?
        id
      end

      def self.existing_draft_id(data)
        return unless data.kind_of?(Hash) && data["code"].to_s.casecmp?("error")

        id = data["message"].to_s[/\AYou already have draft version with ID = ([1-9]\d*)\z/, 1]
        id.to_i if id
      end

      def self.upload_app(token, draft_id, file_path, package_name, aab:)
        extension = aab ? "aab" : "apk"
        mime = aab ? "application/octet-stream" : "application/vnd.android.package-archive"
        url = "/public/v1/application/#{package_name}/version/#{draft_id}/#{extension}"
        response = File.open(file_path, 'rb') do |file|
          connection.post(url) do |req|
            req.headers['Public-Token'] = token
            req.options.read_timeout = 300
            req.options.write_timeout = 300
            unless aab
              req.params['servicesType'] = "Unknown"
              req.params['isMainApk'] = true
            end
            req.body = { file: Faraday::Multipart::FilePart.new(file, mime, File.basename(file_path)) }
          end
        end
        response_body(response, "загрузка #{extension} в черновик #{draft_id}")
      end

      def self.wait_for_version_code(token, package_name, draft_id, expected_code)
        # RuStore can finish processing the file after the upload connection closes.
        13.times do |attempt|
          sleep(10) unless attempt.zero?
          draft = drafts(token, package_name).find { |v| v["versionId"] == draft_id && v["versionStatus"] == "DRAFT" }
          next unless draft

          code = Integer(draft["versionCode"].to_s, 10, exception: false)
          next unless code&.positive?

          return draft if code == expected_code

          UI.user_error!("В черновике #{draft_id} versionCode=#{code}, ожидался #{expected_code}")
        end
        UI.user_error!("RuStore не подтвердил versionCode=#{expected_code} в черновике #{draft_id}. Проверьте его перед повторной загрузкой")
      end

      def self.version_details(token, package_name, version_id)
        response = connection.get("/public/v2/application/#{package_name}/version/#{version_id}") do |req|
          req.headers['Public-Token'] = token
        end
        version = response_body(response, "чтение версии #{version_id}")
        unless version.kind_of?(Hash) && version["versionId"] == version_id
          UI.user_error!("RuStore не подтвердил ID версии #{version_id}")
        end
        version
      end

      def self.delete_draft(token, package_name, draft_id)
        draft = version_details(token, package_name, draft_id)
        UI.user_error!("Версия #{draft_id} не является черновиком") unless draft["versionStatus"] == "DRAFT"

        response = connection.delete("/public/v1/application/#{package_name}/version/#{draft_id}") do |req|
          req.headers['Public-Token'] = token
        end
        response_body(response, "удаление черновика #{draft_id}")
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
