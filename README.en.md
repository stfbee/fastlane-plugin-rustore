# fastlane-plugin-rustore

[![RubyGems](https://img.shields.io/gem/v/fastlane-plugin-rustore.svg)](https://rubygems.org/gems/fastlane-plugin-rustore) [![GitHub Actions](https://github.com/stfbee/fastlane-plugin-rustore/actions/workflows/test.yml/badge.svg?branch=master)](https://github.com/stfbee/fastlane-plugin-rustore/actions/workflows/test.yml)

[Русский](README.md) · **English** · [Changelog](CHANGELOG.md) · [RuStore API](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app)

Use [fastlane](https://fastlane.tools/) to ship Android builds to RuStore. The `rustore` action uploads a draft or submits a version for review. Use `rustore_version` to check its status, publish an approved version, or increase a staged rollout.

## Installation

Use Ruby 3.3+ and a version of fastlane compatible with Faraday 2. Add this line to `fastlane/Pluginfile` and run `bundle install`.

```ruby
gem "fastlane-plugin-rustore", "~> 0.5.0"
```

Store `RUSTORE_KEY_ID` and `RUSTORE_PRIVATE_KEY` as CI secrets. Supply the private key in Base64. Both actions read these variables automatically. The key needs permission to read version statuses, create drafts, and upload files. Grant the corresponding permissions to submit for review, publish, or change the rollout percentage.

## Upload a draft without submitting it for review

This example creates a **real draft**. Set `RUSTORE_PACKAGE_NAME` and `RUSTORE_EXPECTED_VERSION_CODE` to match your build. Add this lane to `fastlane/Fastfile` and adjust the AAB path relative to the project root.

```ruby
platform :android do
  lane :rustore_draft do
    rustore(
      package_name: ENV.fetch("RUSTORE_PACKAGE_NAME"),
      aab: "app-release.aab",
      expected_version_code: Integer(ENV.fetch("RUSTORE_EXPECTED_VERSION_CODE"), 10),
      draft_only: true,
      publish_type: "MANUAL"
    )
  end
end
```

```sh
bundle exec fastlane android rustore_draft
```

Save the numeric ID returned by `rustore`. You can also read it from `lane_context[SharedValues::RUSTORE_VERSION_ID]`. The last confirmed status is in `lane_context[SharedValues::RUSTORE_VERSION_STATUS]`. RuStore assigns the version ID. The Android build has its own `versionCode`.

## Submit for review

The default for `draft_only` is `false`. Submission requires an explicit `publish_type`. The plugin checks the version code, verifies the supplied metadata, and confirms that RuStore accepted the submission. For example, `AUTO_CHECK` means automated checks have started. The review decision comes later.

| Goal | Options for `rustore` |
| --- | --- |
| Keep a draft | `draft_only: true` |
| Publish automatically after approval | `draft_only: false, publish_type: "INSTANTLY"` |
| Wait for manual publication | `draft_only: false, publish_type: "MANUAL"` |
| Schedule publication | `draft_only: false, publish_type: "DELAYED"` and `publish_date_time` |

For [scheduled publication](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app/create-draft-version), use ISO 8601 with a time zone, such as `YYYY-MM-DDTHH:MM:SS+03:00` or UTC with a `Z` suffix. The release must be between 24 hours and 60 days away at submission time. Allow extra time for uploads and processing.

### Builds and metadata

- Choose one primary file with `aab` or `gms_apk`. Pass an optional [Huawei APK](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app/apk-file-upload/file-upload-apk) as `hms_apk`. Both builds must share the same package name and `versionCode`.
- Set `expected_version_code` to the actual Android version code so the plugin can verify the primary upload after a connection failure.
- Set `changelog_path` to a UTF-8 file containing up to 5,000 characters of release notes.
- If developer contacts are missing, supply at least one of `email`, `website`, `vkCommunity`, or `maxMessenger` in `developer_contacts`. For example, use `developer_contacts: { email: "support@example.com" }`.

**New release example.** This call submits the AAB and HMS APK for review. RuStore automatically releases the build to 5% of users after approval. Replace the package name, paths, and version code with your own.

```ruby
version_id = rustore(
  package_name: "com.example.app",
  aab: "app-release.aab",
  hms_apk: "app-hms-release.apk",
  expected_version_code: 42,
  draft_only: false,
  publish_type: "INSTANTLY",
  partial_value: 5
)
```

## Resume a draft

The plugin stops if a draft already exists. It never deletes or replaces it automatically. If creation times out, check the reported IDs before proceeding. If the primary upload loses its response and you supplied `expected_version_code`, the plugin checks the version without uploading the file again.

To resume, pass `draft_id` and `expected_version_code`. Remove all build paths and unset `RUSTORE_AAB`, `RUSTORE_GMS_APK`, and `RUSTORE_HMS_APK`. Keep the original publication mode. The plugin compares the metadata you supply with the [version details](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app/app-version-detail).

This example only checks an existing draft configured for manual publication. To submit the same draft for review, change `draft_only` to `false`.

```ruby
rustore(
  package_name: "com.example.app",
  draft_id: Integer(ENV.fetch("RUSTORE_DRAFT_ID"), 10),
  expected_version_code: 42,
  draft_only: true,
  publish_type: "MANUAL"
)
```

If the HMS upload loses its response, verify both files before submitting. A matching `versionCode` confirms only the primary upload. Files may appear in the web console only after submission for review.

## Manage a version

Save the RuStore ID in the CI variable `RUSTORE_VERSION_ID` and use the matching Android version code. Without `operation`, `rustore_version` only [reads the status](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app/get-version-status) and returns a string. A read requires the package name and ID. Changes also require `expected_version_code`.

```ruby
target = {
  package_name: "com.example.app",
  version_id: Integer(ENV.fetch("RUSTORE_VERSION_ID"), 10),
  expected_version_code: 42
}
status = rustore_version(**target)
```

**[Manual publication](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app/manual-publishing).** Once a `MANUAL` version reaches `READY_FOR_PUBLICATION`, run this call in a separate step with that version's parameters.

```ruby
rustore_version(**target, operation: "publish")
```

**[Staged rollout](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app/publishing-change-settings).** Set the initial percentage when creating an `INSTANTLY` or `MANUAL` version. Once the status is `PARTIAL_ACTIVE`, you can only increase the percentage. Valid values are 5, 10, 25, 50, 75, and 100%. For example, use the partially published version's ID to go from 5% to 25%.

```ruby
rustore_version(**target, operation: "rollout", partial_value: 25)
```

At 100%, the plugin waits for `ACTIVE`. If the response to a publish or rollout request is lost, it checks the result without repeating the POST. Each polling cycle makes up to 13 requests at intervals of up to 10 seconds. Check the version status before retrying after an error or timeout.

## CI setup

You can configure uploads with environment variables. Set `RUSTORE_DRAFT_ID` only for the step that resumes a draft. If it is still set during a new upload, the plugin rejects the combination of a draft ID and a file path.

| `rustore` options | Environment variables |
| --- | --- |
| `aab`, `gms_apk`, `hms_apk` | `RUSTORE_AAB`, `RUSTORE_GMS_APK`, `RUSTORE_HMS_APK` |
| `draft_only`, `draft_id` | `RUSTORE_DRAFT_ONLY`, `RUSTORE_DRAFT_ID` |
| `publish_type`, `publish_date_time` | `RUSTORE_PUBLISH_TYPE`, `RUSTORE_PUBLISH_DATE_TIME` |
| `expected_version_code`, `changelog_path` | `RUSTORE_EXPECTED_VERSION_CODE`, `RUSTORE_CHANGELOG_PATH` |

On one machine, the plugin uses a shared temporary directory to prevent concurrent changes to the same package. Across runners, serialize releases by package name. On GitHub Actions, use the same group in every workflow for the app.

```yaml
concurrency:
  group: rustore-com.example.app
  cancel-in-progress: false
```

Ruby/OpenSSL must trust the certificate for `public-api-m.rustore.ru`. This TLS check requires no credentials. HTTP 404 at the root path is fine. If verification fails, configure the runner's trusted CA certificates.

```sh
bundle exec ruby -rfastlane -rfastlane/plugin/rustore -e 'puts Fastlane::Helper::RustoreHelper.connection.head("/").status'
```

## Upgrading and development

Calls from 0.4.0 work unchanged. When upgrading from 0.3.0, keep `rustore_publish` or use `rustore`. Both accept the same options. Check your primary file selection and specify `publish_type` when submitting for review.

From the plugin repository, run the offline tests and RuboCop, then build the gem.

```sh
bundle install
bundle exec rake
bundle exec gem build fastlane-plugin-rustore.gemspec
```

`bundle exec fastlane test` uploads a real build to RuStore and leaves a draft. Use `bundle exec rake` for offline checks.
