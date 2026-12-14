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
      expected_version_code: 9, publish_type: 'MANUAL' }
  end
  let(:resume) { params.except(:gms_apk).merge(draft_id: 42) }
  let(:draft) { { versionId: 42, versionStatus: 'DRAFT', publishType: 'MANUAL', versionCode: 9 } }
  let(:context) { Fastlane::Actions.lane_context }

  def ok(body)
    [200, headers, JSON.generate(code: 'OK', body: body)]
  end

  def ready
    stubs.get(details) { ok(draft) }
    stubs.get("#{versions}?versionStatuses=DRAFT") { ok(content: [draft]) }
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

  it 'submits a staged release with the same percentage as the draft' do
    stubs.get(details) { ok(draft.merge(partialValue: 10)) }
    stubs.get("#{versions}?versionStatuses=DRAFT") { ok(content: [draft]) }
    stubs.post("#{versions}/42/commit") { ok(nil) }
    stubs.get("#{versions}?ids=42") { ok(content: [draft.merge(versionStatus: 'AUTO_CHECK')]) }
    options = FastlaneCore::Configuration.create(described_class.available_options, resume.merge(partial_value: 10))
    expect(described_class.run(options)).to eq(42)
    stubs.verify_stubbed_calls
  end

  it 'sets the initial rollout percentage for automatic publication and verifies it before submission' do
    params.merge!(partial_value: 5, publish_type: 'INSTANTLY')
    stubs.get(versions) { ok(content: []) }
    stubs.post(versions) do |env|
      expect(JSON.parse(env.body)).to eq('publishType' => 'INSTANTLY', 'partialValue' => 5)
      ok(42)
    end
    stubs.post("#{versions}/42/apk") { ok(nil) }
    stubs.get(versions) { ok(content: [draft]) }
    stubs.get(details) { ok(draft.merge(publishType: 'INSTANTLY', partialValue: 100)) }
    expect(helper).not_to receive(:commit_version)
    expect { described_class.run(params) }.to raise_error(/partialValue/)
    stubs.verify_stubbed_calls
  end

  it 'rejects unsupported percentages and delayed rollouts before auth' do
    expect(helper).not_to receive(:get_token)
    expect { described_class.run(params.merge(partial_value: 20)) }.to raise_error(/partial_value/)
    date = (Time.now + (3 * 86_400)).iso8601
    delayed = params.merge(publish_type: 'DELAYED', publish_date_time: date, partial_value: 10)
    expect { described_class.run(delayed) }.to raise_error(/partial_value/)
  end

  context 'with delayed publication' do
    let(:now) { Time.iso8601('2026-12-14T12:00:00+03:00') }
    let(:date) { '2026-12-16T12:00:00+03:00' }

    before do
      allow(Time).to receive(:now).and_return(now)
      params.merge!(publish_type: 'DELAYED', publish_date_time: date)
    end

    it 'sends a timestamp and compares instants across zones before submission' do
      stubs.get(versions) { ok(content: []) }
      stubs.post(versions) do |env|
        expect(JSON.parse(env.body)).to eq('publishType' => 'DELAYED', 'publishDateTime' => date)
        ok(42)
      end
      stubs.post("#{versions}/42/apk") { ok(nil) }
      stubs.get(versions) { ok(content: [draft]) }
      stubs.get(details) { ok(draft.merge(publishType: 'DELAYED', publishDateTime: '2026-12-16T09:00:00.000Z')) }
      stubs.post("#{versions}/42/commit") { ok(nil) }
      stubs.get("#{versions}?ids=42") { ok(content: [draft.merge(versionStatus: 'AUTO_CHECK')]) }
      expect(described_class.run(params)).to eq(42)
      stubs.verify_stubbed_calls
    end

    it 'rejects missing dates, local times, invalid dates and times outside the window before auth' do
      expect(helper).not_to receive(:get_token)
      [nil, '2026-12-16T12:00:00', '2026-12-32T12:00:00Z', '2026-12-15T08:59:59Z', '2027-02-12T09:00:01Z'].each do |value|
        expect { described_class.run(params.merge(publish_date_time: value)) }.to raise_error(FastlaneCore::Interface::FastlaneError)
      end
      expect { described_class.run(params.merge(publish_type: 'MANUAL')) }.to raise_error(/только для DELAYED/)
    end

    it 'rechecks the minimum delay before submitting a draft' do
      stubs.get(details) { ok(draft.merge(publishType: 'DELAYED', publishDateTime: date)) }
      stubs.get(versions) do
        allow(Time).to receive(:now).and_return(now + 86_401)
        ok(content: [draft])
      end
      expect(helper).not_to receive(:commit_version)
      expect { described_class.run(resume) }.to raise_error(/24 часов/)
    end
  end

  context 'with an additional HMS APK' do
    let(:hms) { Tempfile.new(['huawei', '.apk']) }

    before do
      hms.write('huawei build')
      hms.flush
      params[:hms_apk] = hms.path
    end

    after { hms.close! }

    it 'keeps the legacy action and uploads the additional APK after the main file' do
      stubs.get(versions) { ok(content: []) }
      stubs.post(versions) { ok(42) }
      uploads = []
      stubs.post("#{versions}/42/apk?isMainApk=true&servicesType=Unknown") do |env|
        expect(env.body.read).to include('artifact')
        uploads << :main
        ok(nil)
      end
      stubs.get(versions) { ok(content: [draft]) }
      stubs.post("#{versions}/42/apk?isMainApk=false&servicesType=HMS") do |env|
        expect(env.body.read).to include('huawei build')
        uploads << :hms
        ok(nil)
      end
      legacy = Fastlane::Actions::RustorePublishAction
      config = FastlaneCore::Configuration.create(legacy.available_options, params.merge(draft_only: true))
      expect(legacy.run(config)).to eq(42)
      expect(uploads).to eq([:main, :hms])
      stubs.verify_stubbed_calls
    end

    it 'does not infer HMS success from the main versionCode after a timeout' do
      allow(helper).to receive(:create_draft).and_return(42)
      stubs.post("#{versions}/42/apk?isMainApk=true&servicesType=Unknown") { ok(nil) }
      stubs.get(versions) { ok(content: [draft]) }
      stubs.post("#{versions}/42/apk?isMainApk=false&servicesType=HMS") { raise Faraday::TimeoutError }
      expect(helper).not_to receive(:commit_version)
      expect { described_class.run(params) }.to raise_error(/42.*HMS APK/)
      stubs.verify_stubbed_calls
    end

    it 'rejects invalid HMS combinations before authentication' do
      expect(helper).not_to receive(:get_token)
      [{ gms_apk: nil }, { hms_apk: artifact.path }, { hms_apk: 'missing.apk' }, { gms_apk: nil, draft_id: 42 }].each do |override|
        expect { described_class.run(params.merge(override)) }.to raise_error(FastlaneCore::Interface::FastlaneError)
      end
    end
  end

  it 'rejects invalid options before authentication' do
    expect(helper).not_to receive(:get_token)
    [
      { gms_apk: nil }, { gms_apk: __FILE__ }, { aab: artifact.path }, { changelog_path: 'missing.txt' },
      { package_name: '../other' }, { publish_type: nil }, { publish_type: 'DELAYED' },
      { draft_id: 42 }, { draft_id: 42, gms_apk: nil, expected_version_code: nil },
      { developer_contacts: { wrong: 'field' } }
    ].each do |override|
      expect { described_class.run(params.merge(override)) }.to raise_error(FastlaneCore::Interface::FastlaneError)
    end
  end

  it 'validates the UTF-8 changelog length in characters before authentication' do
    expect(helper).not_to receive(:get_token)
    Tempfile.create('changes') do |file|
      File.write(file.path, 'я' * 5000)
      expect(helper.read_changelog(file.path).size).to eq(5000)
      File.write(file.path, 'я' * 5001)
      expect { described_class.run(params.merge(changelog_path: file.path)) }.to raise_error(/5000/)
    end
  end

  it 'does not race another release of the same package' do
    expect(helper).not_to receive(:get_token)
    File.open(File.join(Dir.tmpdir, 'fastlane-rustore-com.example.ci.lock'), 'a') do |lock|
      lock.flock(File::LOCK_EX)
      expect { described_class.run(params) }.to raise_error(/Уже выполняется/)
    end
  end

  it 'refuses a pre-existing draft even for moderation' do
    stubs.get("#{versions}?versionStatuses=DRAFT") { ok(content: [draft]) }
    expect { described_class.run(params) }.to raise_error(/уже есть черновик 42/)
  end

  it 'never adopts a conflicting draft from a message' do
    stubs.get(versions) { ok(content: []) }
    stubs.post(versions) { [400, headers, '{"code":"error","message":"You already have draft version with ID = 42"}'] }
    expect { described_class.run(params) }.to raise_error(/HTTP 400.*trace-1234/)
    expect(context[:RUSTORE_VERSION_ID]).to be_nil
  end

  it 'checks for drafts after creation times out but never uploads to an unconfirmed ID' do
    stubs.get(versions) { ok(content: []) }
    stubs.post(versions) { raise Faraday::TimeoutError }
    stubs.get(versions) { ok(content: [draft]) }
    expect { described_class.run(params) }.to raise_error(/не подтвердил создание.*42/)
    stubs.verify_stubbed_calls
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

  it 'reports the operation and ID on transport errors without printing the exception payload' do
    stubs.get(details) { raise Faraday::ConnectionFailed, 'secret-token' }
    expect { described_class.run(resume) }.to raise_error(/42.*метаданных.*ConnectionFailed/) do |error|
      expect(error.full_message).not_to include('secret-token')
    end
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
    expect(context[:RUSTORE_VERSION_ID]).to eq(42)
  end

  it 'resumes a matching draft without posting data' do
    ready
    expect(described_class.run(resume.merge(draft_only: true))).to eq(42)
    expect(context[:RUSTORE_VERSION_STATUS]).to eq('DRAFT')
    stubs.verify_stubbed_calls
  end

  it 'does not use a different ID, a stale draft or mismatched metadata' do
    [{ versionId: 43 }, { versionStatus: 'ACTIVE' }, { publishType: 'INSTANTLY' }].each do |override|
      stubs.get(details) { ok(draft.merge(override)) }
      expect { described_class.run(resume) }.to raise_error(FastlaneCore::Interface::FastlaneError)
    end
  end

  it 'checks the requested contacts and changelog without rewriting them' do
    stubs.get(details) { ok(draft.merge(developerContacts: { email: 'ci@example.com' }, whatsNew: 'other')) }
    options = resume.merge(changelog_path: artifact.path, developer_contacts: { email: 'ci@example.com' })
    expect { described_class.run(options) }.to raise_error(/whatsNew/)
    expect { described_class.run(resume.merge(developer_contacts: { email: 'wrong@example.com' })) }.to raise_error(/developerContacts/)
  end

  it 'fails the lane on a rejected commit even with HTTP 200' do
    ready
    stubs.post("#{versions}/42/commit") { [200, headers, '{"code":"error","message":"Rejected"}'] }
    expect { described_class.run(resume) }.to raise_error(/42.*HTTP 200.*Rejected.*trace-1234/)
  end

  it 'reads the exact version after losing the commit response and never submits twice' do
    ready
    calls = 0
    stubs.post("#{versions}/42/commit") do
      calls += 1
      raise Faraday::ConnectionFailed
    end
    stubs.get("#{versions}?ids=42") { ok(content: [draft.merge(versionId: 43, versionStatus: 'ACTIVE')]) }
    stubs.get("#{versions}?ids=42") { ok(content: [draft.merge(versionStatus: 'TAKEN_FOR_MODERATION')]) }
    expect(described_class.run(resume)).to eq(42)
    expect(calls).to eq(1)
    expect(context[:RUSTORE_VERSION_STATUS]).to eq('TAKEN_FOR_MODERATION')
    stubs.verify_stubbed_calls
  end

  it 'fails if moderation was not confirmed within the polling limit' do
    ready
    stubs.post("#{versions}/42/commit") { ok(nil) }
    stubs.get("#{versions}?ids=42") { ok(content: [draft]) }
    expect { described_class.run(resume) }.to raise_error(/не подтвердил отправку версии 42/)
    expect(helper).to have_received(:sleep).exactly(12).times
  end

  it 'reports automated rejection as a failure' do
    ready
    stubs.post("#{versions}/42/commit") { ok(nil) }
    stubs.get("#{versions}?ids=42") { ok(content: [draft.merge(versionStatus: 'AUTO_CHECK_FAILED')]) }
    expect { described_class.run(resume) }.to raise_error(/AUTO_CHECK_FAILED/)
    expect(context[:RUSTORE_VERSION_STATUS]).to eq('AUTO_CHECK_FAILED')
  end
end
