module RailsI18nManager
  class TranslationsImportJob < ApplicationJob

    class ImportAbortedError < StandardError; end

    def perform(translation_app_id:, import_file:, overwrite_existing: false, mark_inactive_translations: false)
      app_record = TranslationApp.find(translation_app_id)

      if import_file.end_with?(".json")
        translations_hash = JSON.parse(File.read(import_file))
      else
        translations_hash = YAML.safe_load(File.read(import_file))
      end

      locales = app_record.all_locales.uniq.reject(&:blank?)
      new_locales = translations_hash.keys - locales

      if new_locales.any?
        raise ImportAbortedError.new("Import aborted. Locale not listed in translation app: #{new_locales.join(', ')}")
      end

      all_keys = RailsI18nManager.fetch_flattened_dot_notation_keys(translations_hash)

      key_records_by_key = app_record.translation_keys.includes(:translation_values).index_by(&:key)

      all_keys.each do |key|
        if key_records_by_key[key].nil?
          key_records_by_key[key] = app_record.translation_keys.new(key: key)
          key_records_by_key[key].save!
        end
      end

      translation_values_to_import = []
      updated_at = Time.current

      key_records_by_key.each do |key, key_record|
        locales.each do |locale|
          split_keys = [locale] + key.split(".").map{|x| x}

          begin
            val = translations_hash.dig(*split_keys)
          rescue StandardError
            raise "Invalid keys: #{split_keys}"
          end

          if val.present?
            val_record = key_record.translation_values.detect{|x| x.locale == locale.to_s }

            if val_record.nil?
              translation_values_to_import << {
                translation_key_id: key_record.id,
                locale: locale,
                translation: val,
                updated_at: updated_at
              }
            elsif val_record.translation.blank? || (overwrite_existing && val_record.translation != val)
              val_record.update!(translation: val)
              next
            end
          end
        end
      end

      TranslationValue.insert_all!(translation_values_to_import) if translation_values_to_import.any?

      if mark_inactive_translations
        app_record.translation_keys
          .where.not(key: all_keys)
          .update_all(active: false)

        app_record.translation_keys
          .where(key: all_keys)
          .update_all(active: true)
      end

      return true
    end

  end
end
