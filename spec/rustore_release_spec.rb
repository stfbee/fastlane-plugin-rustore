require 'tempfile'

describe Fastlane::Actions::RustoreAction, 'CI' do
  let(:helper) { Fastlane::Helper::RustoreHelper }
  let(:stubs) { Faraday::Adapter::Test::Stubs.new }
  let(:headers) { { 'Content-Type' => 'application/json', 'x-request-id' => 'trace-1234' } }
  let(:versions) { '/public/v1/application/com.example.ci/version' }
  let(:details) { '/public/v2/application/com.example.ci/version/42' }
  let(:artifact) { Tempfile.new(['app', '.apk']) }
  let(:params) do
    { package_name: 'com.example.ci', key_id: 'key', private_key: 'stubbed', gms_apk: artifact.path,
      draft_only: true, publish_type: 'MANUAL' }
  end
  def ok(body)
    [200, headers, JSON.generate(code: 'OK', body: body)]
  end

  before do
    artifact.write('artifact')
    artifact.flush
    connection = helper.connection
    connection.adapter(:test, stubs)
    allow(helper).to receive(:connection).and_return(connection)
    allow(helper).to receive(:sleep)
    allow(helper).to receive(:get_token).and_return('secret-token')
  end

  after { artifact.close! }

  it 'never adopts a conflicting draft from a message' do
    stubs.get(versions) { ok(content: []) }
    stubs.post(versions) { [400, headers, '{"code":"error","message":"You already have draft version with ID = 42"}'] }
    expect { described_class.run(params) }.to raise_error(/HTTP 400.*trace-1234/)
  end

  it 'does not accept an invalid ID in a successful response' do
    stubs.get(versions) { ok(content: []) }
    stubs.post(versions) { ok(-1) }
    expect { described_class.run(params) }.to raise_error(/создание черновика.*HTTP 200.*trace-1234/)
  end

  it 'fails safely on malformed JSON without echoing the raw body' do
    stubs.get(versions) { [502, headers, 'not JSON secret-token'] }
    expect { described_class.run(params) }.to raise_error(/HTTP 502.*JSON.*trace-1234/) do |error|
      expect(error.full_message).not_to include('secret-token')
    end
  end

  it 'does not follow a redirect with the public token' do
    stubs.get(versions) { [307, headers.merge('Location' => 'https://other.invalid'), '{}'] }
    expect { described_class.run(params) }.to raise_error(/HTTP 307/)
  end

  it 'never logs the authentication response or secret in DEBUG' do
    allow(helper).to receive(:get_token).and_call_original
    allow(helper).to receive(:rsa_sign).and_return('secret-signature')
    previous = ENV.fetch('DEBUG', nil)
    ENV['DEBUG'] = '1'
    stubs.post('/public/auth/') do
      [401, headers, '{"code":"error","message":"secret-signature","body":{"jwe":"secret-token"}}']
    end
    expect(Fastlane::UI).not_to receive(:message)
    expect { described_class.run(params) }.to raise_error(/авторизация.*HTTP 401.*trace-1234/) do |error|
      expect(error.message).not_to match(/secret-|stubbed/)
    end
  ensure
    ENV['DEBUG'] = previous
  end

  it 'requires a nonempty JWE' do
    allow(helper).to receive(:get_token).and_call_original
    allow(helper).to receive(:rsa_sign).and_return('signature')
    stubs.post('/public/auth/') { ok(jwe: ' ') }
    expect { described_class.run(params) }.to raise_error(/авторизация.*HTTP 200/)
  end

  it 'rejects a malformed key locally without exposing it' do
    allow(helper).to receive(:get_token).and_call_original
    expect(helper).not_to receive(:connection)
    expect { described_class.run(params) }.to raise_error(/RSA/) do |error|
      expect(error.message).not_to include('stubbed')
    end
  end

  it 'reports the failing upload and request ID without secrets or a moderation attempt' do
    stubs.get(versions) { ok(content: []) }
    stubs.post(versions) { ok(42) }
    stubs.post("#{versions}/42/apk") { [400, headers, '{"code":"error","message":"Bad APK\nsecret-token"}'] }
    expect { described_class.run(params) }.to raise_error(/загрузка apk.*42.*HTTP 400.*Bad APK.*trace-1234/) do |error|
      expect(error.message).not_to match(/secret-token|\n/)
    end
  end
end
