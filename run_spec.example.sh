export RUSTORE_PACKAGE_NAME="com.example.package"
export RUSTORE_KEY_ID="<key_id>"
export RUSTORE_PRIVATE_KEY="<long_private_key_string>"
export RUSTORE_PUBLISH_TYPE="MANUAL"
export RUSTORE_DRAFT_ONLY=true
export RUSTORE_EXPECTED_VERSION_CODE=9
export RUSTORE_AAB="path_to_aab_file"
export RUSTORE_CHANGELOG_PATH="./path/to/changelog.txt"

# Реальная загрузка в новый черновик RuStore без отправки на модерацию.
bundle exec fastlane test
