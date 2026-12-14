require 'tempfile'

describe Fastlane::Actions::RustoreAction do
  let(:helper) { Fastlane::Helper::RustoreHelper }
  let(:stubs) { Faraday::Adapter::Test::Stubs.new }
  let(:json_headers) { { 'Content-Type' => 'application/json; charset=utf-8' } }
  let(:versions) { '/public/v1/application/com.example.app/version' }
  let(:details) { '/public/v2/application/com.example.app/version/42' }

  before do
    connection = helper.connection
    connection.adapter(:test, stubs)
    allow(helper).to receive(:connection).and_return(connection)
    allow(helper).to receive(:sleep)
  end

  describe 'draft_only' do
    let(:params) do
      { package_name: 'com.example.app', key_id: 'test-key', private_key: 'stubbed',
        draft_only: true, aab: artifact.path, publish_type: 'MANUAL' }
    end

    let(:artifact) { Tempfile.new(['build', '.aab']) }

    after { artifact.close! }

    before do
      artifact.write('test artifact')
      artifact.flush
      allow(helper).to receive(:get_token).and_return('test-token')
      expect(helper).not_to receive(:commit_version)
    end

    it 'returns the new draft ID and leaves it for the caller' do
      stubs.get("#{versions}?versionStatuses=DRAFT") do
        [200, json_headers, '{"code":"OK","body":{"content":[]}}']
      end
      params[:developer_contacts] = { website: 'https://example.com' }
      stubs.post(versions) do |env|
        expect(JSON.parse(env.body)).to eq('publishType' => 'MANUAL', 'developerContacts' => { 'website' => 'https://example.com' })
        [200, json_headers, '{"code":"OK","body":42}']
      end
      stubs.post("#{versions}/42/aab") { [200, json_headers, '{"code":"OK"}'] }

      config = FastlaneCore::Configuration.create(described_class.available_options, params)
      expect(described_class.run(config)).to eq(42)
      stubs.verify_stubbed_calls
    end

    it 'stops before creating or modifying an existing draft' do
      stubs.get("#{versions}?versionStatuses=DRAFT") do
        [200, json_headers, '{"code":"OK","body":{"content":[{"versionId":42}]}}']
      end
      expect { described_class.run(params) }.to raise_error(FastlaneCore::Interface::FastlaneError, /уже есть черновик/)
    end

    it 'does not reuse a draft that appeared between the check and creation' do
      allow(helper).to receive(:drafts).and_return([])
      stubs.post(versions) do
        [400, json_headers, '{"code":"ERROR","message":"You already have draft version with ID = 42"}']
      end
      expect { described_class.run(params) }.to raise_error(FastlaneCore::Interface::FastlaneError, /HTTP 400/)
    end

    it 'reports upload failures with the draft ID and leaves cleanup to the caller' do
      allow(helper).to receive(:create_draft).and_return(42)
      stubs.post("#{versions}/42/aab") { [200, json_headers, '{"code":"error","message":"Bad AAB"}'] }
      expect { described_class.run(params) }.to raise_error(FastlaneCore::Interface::FastlaneError, /42.*Bad AAB/)
    end

    it 'checks status but refuses to guess the version after a lost response without an expected code' do
      allow(helper).to receive(:create_draft).and_return(42)
      expect(helper).to receive(:upload_app).once.and_raise(Faraday::ConnectionFailed)
      expect(helper).to receive(:version_status).with('test-token', 'com.example.app', 42).and_return('versionCode' => 9)
      expect { described_class.run(params) }.to raise_error(FastlaneCore::Interface::FastlaneError, /42.*versionCode=9/)
    end

    it 'rejects invalid version checks before making any API call' do
      expect(helper).not_to receive(:get_token)
      [{ expected_version_code: -1 }, { expected_version_code: 0 }].each do |options|
        expect { described_class.run(params.merge(options)) }.to raise_error(FastlaneCore::Interface::FastlaneError, /expected_version_code/)
      end
    end

    context 'with an expected version code' do
      let(:draft) { { 'versionId' => 42, 'versionStatus' => 'DRAFT', 'versionCode' => 9 } }

      before do
        params[:expected_version_code] = 9
        allow(helper).to receive(:create_draft).and_return(42)
        allow(helper).to receive(:sleep)
      end

      it 'recovers from a lost response by reading the same draft without reuploading' do
        expect(helper).to receive(:upload_app).once.and_raise(Faraday::ConnectionFailed, 'connection reset')
        allow(helper).to receive(:drafts).and_return([draft.merge('versionCode' => -1)], [draft])
        config = FastlaneCore::Configuration.create(described_class.available_options, params)
        expect(described_class.run(config)).to eq(42)
        expect(helper).to have_received(:sleep).once
      end

      it 'does not accept an unrelated version or a different status after timeout' do
        expect(helper).to receive(:upload_app).once.and_raise(Faraday::TimeoutError)
        allow(helper).to receive(:drafts).and_return([draft.merge('versionId' => 7), draft.merge('versionStatus' => 'ACTIVE')])
        expect { described_class.run(params) }.to raise_error(FastlaneCore::Interface::FastlaneError, /не подтвердил.*42/)
      end

      it 'rejects a mismatched version even after a successful upload' do
        allow(helper).to receive(:upload_app)
        allow(helper).to receive(:drafts).and_return([draft.merge('versionCode' => 8)])
        expect { described_class.run(params) }.to raise_error(FastlaneCore::Interface::FastlaneError, /versionCode=8/)
      end

      it 'does not mask a rejection by RuStore' do
        stubs.post("#{versions}/42/aab") { [400, json_headers, '{"code":"ERROR","message":"Bad AAB"}'] }
        expect(helper).not_to receive(:drafts)
        expect { described_class.run(params) }.to raise_error(FastlaneCore::Interface::FastlaneError, /Bad AAB/)
      end
    end
  end

  it 'reads the specified version before deleting a draft' do
    stubs.get(details) { [200, json_headers, '{"code":"OK","body":{"versionId":42,"versionStatus":"DRAFT"}}'] }
    stubs.delete("#{versions}/42") { [200, json_headers, '{"code":"OK"}'] }
    helper.delete_draft('test-token', 'com.example.app', 42)
    stubs.verify_stubbed_calls
  end

  it 'refuses to delete an active release' do
    stubs.get(details) { [200, json_headers, '{"code":"OK","body":{"versionId":42,"versionStatus":"ACTIVE"}}'] }
    expect { helper.delete_draft('test-token', 'com.example.app', 42) }
      .to raise_error(FastlaneCore::Interface::FastlaneError, /не является черновиком/)
  end

  { aab: 'aab', gms_apk: 'apk' }.each do |option, extension|
    it "uploads an #{extension.upcase} file using the Faraday middleware stack" do
      stubs.post('/public/auth/') do |env|
        expect(env.request_headers['Content-Type']).to eq('application/json')
        expect(JSON.parse(env.body)).to include('keyId' => 'test-key')
        [200, json_headers, '{"code":"OK","body":{"jwe":"test-token"}}']
      end
      stubs.get("#{versions}?versionStatuses=DRAFT") { [200, json_headers, '{"code":"OK","body":{"content":[]}}'] }
      stubs.post(versions) do |env|
        expect(JSON.parse(env.body)).to eq('publishType' => 'MANUAL')
        [200, json_headers, '{"code":"OK","body":42}']
      end
      stubs.post("#{versions}/42/#{extension}") do |env|
        expect(env.request_headers['Public-Token']).to eq('test-token')
        expect(env.request_headers['Content-Type']).to start_with('multipart/form-data; boundary=')
        expect(env.body.read).to include('name="file"', 'test artifact')
        [200, json_headers, '{"code":"OK"}']
      end
      stubs.get("#{versions}?versionStatuses=DRAFT") do
        [200, json_headers, '{"code":"OK","body":{"content":[{"versionId":42,"versionStatus":"DRAFT","versionCode":9}]}}']
      end
      stubs.get(details) do
        [200, json_headers, '{"code":"OK","body":{"versionId":42,"versionStatus":"DRAFT","publishType":"MANUAL"}}']
      end
      stubs.post("#{versions}/42/commit") { [200, json_headers, '{"code":"OK"}'] }
      stubs.get("#{versions}?ids=42") do
        [200, json_headers, '{"code":"OK","body":{"content":[{"versionId":42,"versionStatus":"AUTO_CHECK"}]}}']
      end

      Tempfile.create(['app', ".#{extension}"]) do |file|
        file.write('test artifact')
        file.close
        described_class.run(
          option => file.path,
          package_name: 'com.example.app',
          key_id: 'test-key',
          private_key: Base64.strict_encode64(OpenSSL::PKey::RSA.generate(2048).to_der),
          publish_type: 'MANUAL'
        )
      end
      stubs.verify_stubbed_calls
    end
  end
end
