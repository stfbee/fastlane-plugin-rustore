describe Fastlane::Actions::RustoreVersionAction do
  let(:helper) { Fastlane::Helper::RustoreHelper }
  let(:stubs) { Faraday::Adapter::Test::Stubs.new }
  let(:path) { '/public/v1/application/com.example.app/version' }
  let(:args) { { package_name: 'com.example.app', key_id: 'id', private_key: 'stub', version_id: 42 } }
  let(:ready) { { versionId: 42, versionCode: 9, versionStatus: 'READY_FOR_PUBLICATION', publishType: 'MANUAL' } }
  let(:partial) { ready.merge(versionStatus: 'PARTIAL_ACTIVE', partialValue: 10) }
  let(:publish) { args.merge(operation: 'publish', expected_version_code: 9) }
  let(:rollout) { publish.merge(operation: 'rollout', partial_value: 25) }

  def ok(body = nil)
    [200, { 'Content-Type' => 'application/json' }, JSON.generate(code: 'OK', body: body)]
  end

  def state(version)
    stubs.get("#{path}?ids=42") { ok(content: [version]) }
  end

  before do
    connection = helper.connection
    connection.adapter(:test, stubs)
    allow(helper).to receive(:connection).and_return(connection)
    allow(helper).to receive(:sleep)
    allow(helper).to receive(:get_token).and_return('token')
  end

  after { stubs.verify_stubbed_calls }

  it 'only reads the selected version by default' do
    state(ready)
    params = FastlaneCore::Configuration.create(described_class.available_options, args)
    expect(described_class.run(params)).to eq('READY_FOR_PUBLICATION')
    expect(Fastlane::Actions.lane_context[:RUSTORE_VERSION_ID]).to eq(42)
  end

  it 'requires explicit operation, ID, version code and a valid percentage for a rollout' do
    expect(helper).not_to receive(:get_token)
    [args.merge(version_id: 0), args.merge(operation: 'publish'), args.merge(operation: 'delete'),
     args.merge(partial_value: 50), rollout.except(:partial_value), rollout.merge(partial_value: 99)].each do |params|
      expect { described_class.run(params) }.to raise_error(FastlaneCore::Interface::FastlaneError)
    end
  end

  it 'refuses a different code, a missing version, a delayed publication or an unapproved version' do
    [ready.merge(versionCode: 8), ready.merge(versionId: 43), ready.merge(publishType: 'DELAYED'),
     ready.merge(versionStatus: 'MODERATION')].each do |version|
      state(version)
      expect { described_class.run(publish) }.to raise_error(FastlaneCore::Interface::FastlaneError)
    end
  end

  it 'publishes an approved manual version once and confirms the result even after a timeout' do
    state(ready)
    sent = 0
    stubs.post("#{path}/42/publish") do |env|
      expect(env.request_headers['Public-Token']).to eq('token')
      sent += 1
      raise Faraday::TimeoutError
    end
    state(ready)
    state(ready.merge(versionStatus: 'ACTIVE'))
    expect(described_class.run(publish)).to eq('ACTIVE')
    expect(sent).to eq(1)
    expect(Fastlane::Actions.lane_context[:RUSTORE_VERSION_STATUS]).to eq('ACTIVE')
  end

  it 'does not assume a successful POST means a release went live' do
    state(ready)
    stubs.post("#{path}/42/publish") { ok }
    expect { described_class.run(publish) }.to raise_error(/не подтвердил/)
  end

  it 'propagates a rejected operation and retains the last confirmed status' do
    state(ready)
    stubs.post("#{path}/42/publish") { [403, {}, JSON.generate(code: "ERROR", message: "Forbidden")] }
    expect { described_class.run(publish) }.to raise_error(/HTTP 403/)
    expect(Fastlane::Actions.lane_context[:RUSTORE_VERSION_STATUS]).to eq("READY_FOR_PUBLICATION")
  end

  it 'does not mistake an unchanged rollout percentage for confirmation' do
    state(partial)
    stubs.post("#{path}/42/publish-settings") { ok }
    expect { described_class.run(rollout) }.to raise_error(/не подтвердил/)
  end

  it 'confirms the new percentage even when the status stays the same' do
    state(partial)
    stubs.post("#{path}/42/publish-settings") do |env|
      expect(JSON.parse(env.body)).to eq('partialValue' => 25)
      ok
    end
    state(partial)
    state(partial.merge(partialValue: 25))
    expect(described_class.run(rollout)).to eq('PARTIAL_ACTIVE')
  end

  it 'waits for ACTIVE when finishing a rollout' do
    state(partial)
    stubs.post("#{path}/42/publish-settings") { ok }
    state(partial.merge(partialValue: 100))
    state(partial.merge(versionStatus: 'ACTIVE', partialValue: 100))
    expect(described_class.run(rollout.merge(partial_value: 100))).to eq('ACTIVE')
  end

  it 'rejects decreases, repeats and unpublished versions' do
    [partial.merge(partialValue: 50), partial.merge(partialValue: 25), ready].each do |version|
      state(version)
      expect { described_class.run(rollout) }.to raise_error(FastlaneCore::Interface::FastlaneError)
    end
  end
end
