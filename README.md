# Fastlane Rustore plugin

[![fastlane Plugin Badge](https://rawcdn.githack.com/fastlane/fastlane/master/fastlane/assets/plugin-badge.svg)](https://rubygems.org/gems/fastlane-plugin-rustore) [![stability-wip](https://img.shields.io/badge/stability-wip-lightgrey.svg)](https://github.com/mkenney/software-guides/blob/master/STABILITY-BADGES.md#work-in-progress)

## Загрузка в черновик

Для версии из этой ветки нужны Ruby 3.3+ и fastlane с Faraday 2. Проверьте, что Ruby/OpenSSL доверяет [цепочке сертификатов RuStore](https://www.rustore.ru/help/developers/monetization/payment-callback/Preparing-the-server-for-RuStore%20API) для `public-api-m.rustore.ru`. Ключу нужны права на чтение статусов, создание черновика и загрузку файла.

Передайте `draft_only: true` или задайте `RUSTORE_DRAFT_ONLY=true`. Action проверит наличие черновика, создаст новый, загрузит APK или AAB и вернёт числовой `versionId` без отправки на модерацию.

```ruby
draft_id = rustore(
  package_name: "com.example.app",
  key_id: ENV.fetch("RUSTORE_KEY_ID"),
  private_key: ENV.fetch("RUSTORE_PRIVATE_KEY"),
  aab: "app-release.aab",
  draft_only: true,
  expected_version_code: 9,
  publish_type: "MANUAL",
  developer_contacts: { email: "support@example.com" }
)
```

Для CI укажите в `expected_version_code` или `RUSTORE_EXPECTED_VERSION_CODE` фактический versionCode сборки. Параметр доступен только при `draft_only: true`. Плагин проверяет код в созданном черновике до 13 раз с интервалом 10 секунд, в том числе при обрыве связи или таймауте загрузки. Файл отправляется один раз. Если код не подтвердился или API вернул ошибку, шаг завершается с ошибкой. Без этого параметра для успеха нужен ответ RuStore об успешной загрузке.

При существующем черновике запуск с `draft_only: true` завершится с ошибкой. Запускайте загрузки для одного пакета последовательно. При сбое после создания черновика его ID останется в логе. Удаление выполняется отдельно. В консоли RuStore файл может стать виден только после отправки на модерацию.

По умолчанию `draft_only: false` — после загрузки action отправляет версию на модерацию. `publish_type: "MANUAL"` управляет публикацией после одобрения.

## Поехали

Для начала добавь плагин в ваш fastlane проект:

```bash
fastlane add_plugin rustore
```

После чего в каком-нибудь лейне дергай экшен плагина:

```
    rustore(
        aab: "../../app-release.aab",
        gms_apk: "../../app-release.apk",
        package_name: "com.example.example",
        publish_type: "MANUAL",
        key_id: "123123",
        private_key: ENV.fetch("RUSTORE_PRIVATE_KEY"),
        changelog_path: "./metadata/android/ru-RU/changelogs/default.txt"
    )
```

- `aab` - путь до .aab (если указан, то вместо gms_apk будет загружен только aab)
- `gms_apk` - путь до .apk, который лучше скачать с гугл плея, у фастлейна даже есть для этого [инструмент](https://docs.fastlane.tools/actions/download_from_play_store/)
- `package_name` - название пакета
- `publish_type` - тип публикации (MANUAL - ручная, DELAYED - отложенная, INSTANTLY - автоматическая после модерации). По умолчанию - INSTANTLY
- `key_id` и `private_key` — ID и закрытый ключ из RuStore Консоли
- `developer_contacts` — контакты версии. Если они ещё не заполнены, передайте хотя бы одно поле из `email`, `website`, `vkCommunity`, `maxMessenger`
- `changelog_path` - путь до текстового файла с текстом Что нового? (должен быть не более 500 символов)

## Ссылочки

- [_fastlane_](https://github.com/fastlane/fastlane)
- [Plugins Troubleshooting](https://docs.fastlane.tools/plugins/plugins-troubleshooting/)
- [Plugins documentation](https://docs.fastlane.tools/plugins/create-plugin/)
- [RuStore API](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app)
