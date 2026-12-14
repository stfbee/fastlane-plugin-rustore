# Fastlane Rustore plugin

[![fastlane Plugin Badge](https://rawcdn.githack.com/fastlane/fastlane/master/fastlane/assets/plugin-badge.svg)](https://rubygems.org/gems/fastlane-plugin-rustore) [![stability-wip](https://img.shields.io/badge/stability-wip-lightgrey.svg)](https://github.com/mkenney/software-guides/blob/master/STABILITY-BADGES.md#work-in-progress)

## Выбор сценария

| Цель | Параметры `rustore` | Что произойдёт после одобрения |
| --- | --- | --- |
| Только загрузка | `draft_only: true` | Проверка не запускается |
| Автоматический выпуск | `draft_only: false, publish_type: "INSTANTLY"` | RuStore выпустит версию |
| Ручной выпуск | `draft_only: false, publish_type: "MANUAL"` | Версия будет ждать публикации |
| Выпуск по расписанию | `draft_only: false, publish_type: "DELAYED", publish_date_time: …` | Публикацией управляет RuStore по заданной дате |

Успех шага отправки означает, что RuStore принял версию на проверку. Финальный статус можно узнать позже по ID. При продолжении существующего черновика укажите тот же режим публикации, с которым он был создан.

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

Для CI передайте фактический код сборки через `expected_version_code` или `RUSTORE_EXPECTED_VERSION_CODE`. Плагин ждёт подтверждения в [списке версий](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app/get-version-status) даже при потере ответа на загрузку. Он сверяет ID, статус `DRAFT` и код версии. Повторно файл не отправляется. Без ожидаемого кода потеря ответа завершает шаг ошибкой.

## Установка и переход на 0.5.0

Укажите версию в `fastlane/Pluginfile` и запустите `bundle install`. Если в проекте остался fastlane на Faraday 1, обновите fastlane до версии с поддержкой Faraday 2.

```ruby
gem "fastlane-plugin-rustore", "~> 0.5.0"
```

При обновлении с 0.4.0 существующие вызовы менять не нужно. Для перехода с 0.3.0 проверьте параметры загрузки и публикации.

- Имя `rustore_publish` из версии 0.3.0 сохранено. Оба action используют одни и те же параметры и проверки.
- Для новой версии передайте один основной файл через `aab` или `gms_apk`. Одновременная передача обоих путей завершится ошибкой.
- Дополнительный APK с тем же versionCode передайте через `hms_apk` или `RUSTORE_HMS_APK`. После подтверждения основной сборки плагин загружает его как [дополнительный HMS APK](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app/apk-file-upload/file-upload-apk). При обрыве связи на этом шаге проверьте наличие обоих файлов перед продолжением по ID.
- Для отправки на модерацию укажите `draft_only: false` (по умолчанию) и обязательно выберите `publish_type`. При `MANUAL` после одобрения нужна ручная публикация, при `INSTANTLY` приложение выйдет автоматически.
- Для `DELAYED` задайте `publish_date_time` или `RUSTORE_PUBLISH_DATE_TIME` в формате `YYYY-MM-DDTHH:MM:SS+03:00` или UTC с суффиксом `Z`. [Срок публикации](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app/create-draft-version) — от 24 часов до 60 дней с момента отправки на модерацию. Заложите время на загрузку и обработку файлов.
- `changelog_path` указывает на UTF-8 файл «Что нового?» длиной до 5000 символов. Если контакты ещё не заполнены, в `developer_contacts` передайте хотя бы одно поле из `email`, `website`, `vkCommunity`, `maxMessenger`.
- Храните `RUSTORE_KEY_ID` и `RUSTORE_PRIVATE_KEY` в секретах CI. Приватный ключ передавайте в Base64.

Перед отправкой на модерацию плагин дожидается положительного кода версии и сверяет тип публикации и переданные метаданные. После отправки он проверяет статус по ID. При потере ответа на отправку выполняются только запросы чтения. Каждая проверка состояния занимает до 13 запросов с интервалом до 10 секунд. Истечение времени ожидания, отказ API или отрицательный статус завершают шаг ошибкой.

Action возвращает числовой ID версии. В Fastlane он также доступен через `lane_context[SharedValues::RUSTORE_VERSION_ID]`. Последний подтверждённый статус доступен через `lane_context[SharedValues::RUSTORE_VERSION_STATUS]`. Например, `AUTO_CHECK` означает начало автоматической проверки. Решение модератора может измениться позднее.

## Повторный запуск

При существующем черновике создание новой версии останавливается. Если при создании оборвалась связь, проверьте найденные ID и выберите нужный черновик. Для продолжения с уже загруженным файлом укажите `draft_id` и `expected_version_code`. Уберите параметры файлов и переменные `RUSTORE_AAB`, `RUSTORE_GMS_APK`. Переданные метаданные сверяются с [данными черновика](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app/app-version-detail). Этот пример только проверяет черновик.

```ruby
rustore(
  package_name: "com.example.app",
  key_id: ENV.fetch("RUSTORE_KEY_ID"),
  private_key: ENV.fetch("RUSTORE_PRIVATE_KEY"),
  draft_id: Integer(ENV.fetch("RUSTORE_DRAFT_ID"), 10),
  expected_version_code: Integer(ENV.fetch("RUSTORE_EXPECTED_VERSION_CODE"), 10),
  draft_only: true,
  publish_type: "MANUAL"
)
```

При продолжении также уберите `RUSTORE_HMS_APK`. Если файл отсутствует, дождитесь обработки или проверьте черновик вручную. Плагин не удаляет и не заменяет его автоматически. В консоли RuStore файл может стать виден только после отправки на модерацию.

## Управление версией после отправки

Команда `rustore_version` и параметр `partial_value` доступны с версии 0.5.0. Во всех примерах ключи берутся из `RUSTORE_KEY_ID` и `RUSTORE_PRIVATE_KEY`.

Сохраните ID версии, который вернул `rustore`. Здесь `version_id` обозначает ID RuStore, а `expected_version_code` — код Android-сборки. Без `operation` выполняется только [проверка статуса](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app/get-version-status).

```ruby
target = {
  package_name: "com.example.app",
  version_id: Integer(ENV.fetch("RUSTORE_VERSION_ID"), 10),
  expected_version_code: 9
}
status = rustore_version(**target)
```

Для [ручного выпуска](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app/manual-publishing) запустите отдельный шаг, когда версия `MANUAL` перейдёт в `READY_FOR_PUBLICATION`.

```ruby
rustore_version(**target, operation: "publish")
```

Для поэтапного выпуска задайте начальную долю при создании версии. Например, автоматическая публикация для 5% пользователей после модерации выглядит так.

```ruby
version_id = rustore(
  package_name: "com.example.app", aab: "app-release.aab",
  expected_version_code: 9, draft_only: false,
  publish_type: "INSTANTLY", partial_value: 5
)
```

При `PARTIAL_ACTIVE` можно [увеличить долю](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app/publishing-change-settings). Передайте в `target` ID этой версии.

```ruby
rustore_version(**target, operation: "rollout", partial_value: 25)
```

Доступны 5, 10, 25, 50, 75 и 100%. Начальную долю можно задать для `INSTANTLY` и `MANUAL`. Для завершения раскатки выберите 100%. Плагин дождётся `ACTIVE`. Если ответ на изменение потерян, плагин проверит результат чтением без повторного POST.

## Запуск в CI

Плагин блокирует параллельные запуски для одного пакета в общем временном каталоге. Для разных машин настройте общую очередь по имени пакета. Например, в GitHub Actions для всех workflow одного приложения используйте одинаковую группу.

```yaml
concurrency:
  group: rustore-com.example.app
  cancel-in-progress: false
```

Для проверки TLS из рабочего окружения выполните команду ниже. Она не использует ключи. Для корневого URL допустим HTTP 404. При ошибке проверки сертификата настройте доверенный CA в Ruby/OpenSSL.

```bash
bundle exec ruby -rfastlane -rfastlane/plugin/rustore -e 'puts Fastlane::Helper::RustoreHelper.connection.head("/").status'
```

В репозитории плагина `bundle exec rake` запускает автономные тесты и RuboCop. Ручной запуск `bundle exec fastlane test` с переменными из `run_spec.example.sh` создаёт реальный черновик и оставляет его в RuStore. Используйте отдельное тестовое приложение. Для работы интеграции с правами на модерацию нужны также доступы к чтению деталей версии и отправке на проверку.

## Ссылочки

- [_fastlane_](https://github.com/fastlane/fastlane)
- [Plugins Troubleshooting](https://docs.fastlane.tools/plugins/plugins-troubleshooting/)
- [Plugins documentation](https://docs.fastlane.tools/plugins/create-plugin/)
- [RuStore API](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app)
