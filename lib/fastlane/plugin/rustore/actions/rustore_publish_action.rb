require_relative 'rustore_action'

module Fastlane
  module Actions
    # Retain the action name used by 0.3.0 with the same safeguards as rustore.
    class RustorePublishAction < RustoreAction
    end
  end
end
