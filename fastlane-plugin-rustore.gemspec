lib = File.expand_path("lib", __dir__)
$LOAD_PATH.unshift(lib) unless $LOAD_PATH.include?(lib)
require 'fastlane/plugin/rustore/version'

Gem::Specification.new do |spec|
  spec.name          = 'fastlane-plugin-rustore'
  spec.version       = Fastlane::Rustore::VERSION
  spec.author        = 'Vladislav Onishchenko'
  spec.email         = 'pinkey.950@gmail.com'

  spec.summary       = 'Rustore fastlane integration plugin'
  spec.homepage      = "https://github.com/stfbee/fastlane-plugin-rustore"
  spec.license       = "MIT"

  spec.files         = Dir["lib/**/*"] + %w(README.md LICENSE)
  spec.require_paths = ['lib']

  spec.required_ruby_version = '>= 3.3'

  spec.add_dependency('base64', '~> 0.3')
  spec.add_dependency('faraday', '~> 2.16')
  spec.add_dependency('faraday-follow_redirects', '~> 0.5')
  spec.add_dependency('faraday-multipart', '~> 1.2')
  spec.add_dependency('logger', '~> 1.7')

  spec.add_development_dependency('bundler', '~> 4.1')
  spec.add_development_dependency('fastlane', '~> 2.243')
  spec.add_development_dependency('pry', '~> 0.16')
  spec.add_development_dependency('rake', '~> 13.4')
  spec.add_development_dependency('rspec', '~> 3.13')
  spec.add_development_dependency('rspec_junit_formatter', '~> 0.8')
  spec.add_development_dependency('rubocop', '~> 1.93')
  spec.add_development_dependency('rubocop-performance', '~> 1.27')
  spec.add_development_dependency('rubocop-require_tools', '~> 0.3')
  spec.add_development_dependency('simplecov', '~> 1.3')
end
