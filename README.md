# fastlane-plugin-rustore

[![RubyGems](https://img.shields.io/gem/v/fastlane-plugin-rustore.svg)](https://rubygems.org/gems/fastlane-plugin-rustore) [![GitHub Actions](https://github.com/stfbee/fastlane-plugin-rustore/actions/workflows/test.yml/badge.svg?branch=master)](https://github.com/stfbee/fastlane-plugin-rustore/actions/workflows/test.yml)

**Русский** · [English](README.en.md) · [История изменений](CHANGELOG.md) · [RuStore API](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app)

Плагин для [fastlane](https://fastlane.tools/) загружает Android-сборки в RuStore. Через `rustore` можно оставить черновик или отправить версию на модерацию. Через `rustore_version` можно узнать статус, выпустить одобренную версию или увеличить долю пользователей.

## Установка

Нужны Ruby 3.3+ и fastlane с Faraday 2. Добавьте в `fastlane/Pluginfile` следующую строку и выполните `bundle install`.

```ruby
gem "fastlane-plugin-rustore", "~> 0.5.0"
```

Сохраните `RUSTORE_KEY_ID` и `RUSTORE_PRIVATE_KEY` в секретах CI. Передавайте приватный ключ в Base64. Оба действия читают эти переменные автоматически. Для черновика ключу нужны права на чтение статусов, создание черновика и загрузку файлов. Для отправки на модерацию, публикации и изменения доли выдайте соответствующие права.

## Первая загрузка без модерации

Этот пример создаёт **реальный черновик**. Задайте `RUSTORE_PACKAGE_NAME` и `RUSTORE_EXPECTED_VERSION_CODE` из своей сборки. В `fastlane/Fastfile` укажите путь к AAB от корня проекта.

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

Сохраните числовой ID, который вернул `rustore`. Он доступен в `lane_context[SharedValues::RUSTORE_VERSION_ID]`, а последний подтверждённый статус — в `lane_context[SharedValues::RUSTORE_VERSION_STATUS]`. ID присваивает RuStore. У Android-сборки свой `versionCode`.

## Отправка на модерацию

По умолчанию `draft_only` равен `false`. Для отправки обязательно укажите `publish_type`. Плагин проверяет код сборки, переданные метаданные и принятие версии на проверку. Например, статус `AUTO_CHECK` означает, что автоматическая проверка началась. Решение модератора придёт позже.

| Цель | Параметры `rustore` |
| --- | --- |
| Оставить черновик | `draft_only: true` |
| Выпустить сразу после одобрения | `draft_only: false, publish_type: "INSTANTLY"` |
| Дождаться ручного выпуска | `draft_only: false, publish_type: "MANUAL"` |
| Запланировать выпуск | `draft_only: false, publish_type: "DELAYED"` и `publish_date_time` |

Для [отложенной публикации](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app/create-draft-version) задайте время в ISO 8601 с часовым поясом, например `YYYY-MM-DDTHH:MM:SS+03:00` или UTC с суффиксом `Z`. На момент отправки до выпуска должно оставаться от 24 часов до 60 дней. Учтите время загрузки и обработки файлов.

### Сборки и метаданные

- Выберите один основной файл через `aab` или `gms_apk`. Дополнительный [APK для Huawei](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app/apk-file-upload/file-upload-apk) передайте через `hms_apk`. У обоих файлов должны совпадать пакет и `versionCode`.
- Через `expected_version_code` передайте фактический код сборки. Он позволяет проверить основной файл после обрыва связи.
- В `changelog_path` укажите путь к файлу «Что нового?» в UTF-8 до 5000 символов.
- Если контакты разработчика ещё не заполнены, передайте хотя бы одно поле в `developer_contacts`. Поддерживаются `email`, `website`, `vkCommunity` и `maxMessenger`. Пример — `developer_contacts: { email: "support@example.com" }`.

**Пример для нового релиза.** Этот вызов отправляет AAB и HMS APK на модерацию. После одобрения RuStore автоматически выпустит версию для 5% пользователей. Замените пакет, пути и код версии на свои.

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

## Продолжение работы с черновиком

Если черновик уже есть, плагин останавливается. Он не удаляет и не заменяет существующую версию. После таймаута при создании проверьте найденные ID. При потере ответа на загрузку основного файла с указанным `expected_version_code` плагин проверит версию без повторной загрузки.

Для продолжения укажите `draft_id` и `expected_version_code`. Уберите все пути к сборкам, в том числе переменные `RUSTORE_AAB`, `RUSTORE_GMS_APK` и `RUSTORE_HMS_APK`. Укажите тот же тип публикации, с которым создавали черновик. Плагин сверит переданные метаданные с [данными версии](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app/app-version-detail).

Этот пример только проверяет существующий черновик с ручным выпуском. Для отправки этого же черновика на модерацию измените `draft_only` на `false`.

```ruby
rustore(
  package_name: "com.example.app",
  draft_id: Integer(ENV.fetch("RUSTORE_DRAFT_ID"), 10),
  expected_version_code: 42,
  draft_only: true,
  publish_type: "MANUAL"
)
```

После обрыва связи при загрузке HMS проверьте наличие обоих файлов перед отправкой на модерацию. Совпадение `versionCode` подтверждает только основную сборку. В веб-консоли файлы могут появиться лишь после отправки на модерацию.

## Управление версией

Сохраните ID нужной версии в переменной CI `RUSTORE_VERSION_ID` и подставьте её код сборки. Вызов `rustore_version` без `operation` только [читает статус](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app/get-version-status) и возвращает строку. Для чтения достаточно ID и пакета. Для изменений обязателен и `expected_version_code`.

```ruby
target = {
  package_name: "com.example.app",
  version_id: Integer(ENV.fetch("RUSTORE_VERSION_ID"), 10),
  expected_version_code: 42
}
status = rustore_version(**target)
```

**[Ручной выпуск](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app/manual-publishing).** После перехода версии `MANUAL` в `READY_FOR_PUBLICATION` выполните отдельным шагом следующий вызов с параметрами этой версии.

```ruby
rustore_version(**target, operation: "publish")
```

**[Поэтапная публикация](https://www.rustore.ru/help/work-with-rustore-api/api-upload-publication-app/publishing-change-settings).** Начальную долю можно задать при создании версии `INSTANTLY` или `MANUAL`. При статусе `PARTIAL_ACTIVE` долю можно только увеличить. Доступны 5, 10, 25, 50, 75 и 100%. Например, для перехода с 5% на 25% используйте ID частично опубликованной версии.

```ruby
rustore_version(**target, operation: "rollout", partial_value: 25)
```

При выборе 100% плагин ждёт статуса `ACTIVE`. Если ответ на публикацию или изменение доли потерян, результат проверяется чтением без повторного POST. На каждую проверку отводится до 13 запросов с интервалом до 10 секунд. При ошибке или таймауте проверьте статус версии перед повторным запуском.

## Настройка CI

Параметры загрузки можно задать переменными окружения. Задавайте `RUSTORE_DRAFT_ID` только на шаге продолжения черновика. Если он останется в окружении при новой загрузке, плагин отклонит сочетание ID и пути к файлу.

| Параметры `rustore` | Переменные окружения |
| --- | --- |
| `aab`, `gms_apk`, `hms_apk` | `RUSTORE_AAB`, `RUSTORE_GMS_APK`, `RUSTORE_HMS_APK` |
| `draft_only`, `draft_id` | `RUSTORE_DRAFT_ONLY`, `RUSTORE_DRAFT_ID` |
| `publish_type`, `publish_date_time` | `RUSTORE_PUBLISH_TYPE`, `RUSTORE_PUBLISH_DATE_TIME` |
| `expected_version_code`, `changelog_path` | `RUSTORE_EXPECTED_VERSION_CODE`, `RUSTORE_CHANGELOG_PATH` |

На одной машине плагин блокирует одновременные изменения одного пакета через общий временный каталог. Для разных раннеров используйте одну очередь на пакет. В GitHub Actions задайте одинаковую группу во всех workflow приложения.

```yaml
concurrency:
  group: rustore-com.example.app
  cancel-in-progress: false
```

Ruby/OpenSSL должен доверять сертификату `public-api-m.rustore.ru`. Для проверки TLS без ключей выполните команду ниже. На корневом пути допустим HTTP 404. При ошибке проверки настройте доверенный сертификат на раннере.

```sh
bundle exec ruby -rfastlane -rfastlane/plugin/rustore -e 'puts Fastlane::Helper::RustoreHelper.connection.head("/").status'
```

## Обновление и разработка

С версии 0.4.0 можно обновиться без изменения вызовов. При переходе с 0.3.0 сохраните имя `rustore_publish` или используйте `rustore`. Обе команды принимают одинаковые параметры. Проверьте выбор основного файла и явно задайте `publish_type` для отправки на модерацию.

В репозитории плагина установите зависимости, запустите тесты и RuboCop, затем соберите gem.

```sh
bundle install
bundle exec rake
bundle exec gem build fastlane-plugin-rustore.gemspec
```

`bundle exec fastlane test` выполняет реальную загрузку в RuStore и оставляет черновик. Для локальной проверки кода достаточно `bundle exec rake`.
