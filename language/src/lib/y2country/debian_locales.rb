require "yast"
require "yast2/execute"

module Y2Country
  # Debian port: the languages of the system are the locales generated from
  # /etc/locale.gen by locale-gen (package locales); Debian has no language
  # packages to install and no /etc/sysconfig/language. The main language is
  # written by systemd-localed ("localectl set-locale"), which Debian stores in
  # /etc/default/locale; localed refuses a locale that is not generated.
  module DebianLocales
    LOCALE_GEN = "/etc/locale.gen".freeze
    SUPPORTED = "/usr/share/i18n/SUPPORTED".freeze
    LOCALES_DIR = "/usr/share/i18n/locales".freeze
    ZONE_TAB = "/usr/share/zoneinfo/zone.tab".freeze

    class << self
      include Yast::Logger

      # Locale name of a YaST language code, as in /usr/share/i18n/SUPPORTED:
      # "de_CH" => "de_CH.UTF-8", "ca_ES@valencia" => "ca_ES.UTF-8@valencia";
      # a few UTF-8 locales have no ".UTF-8" in their name ("aa_ER@saaho")
      def locale_for(lang)
        lang = lang.sub(/\.[^@]*/, "")
        return supported_utf8[lang] if supported_utf8.key?(lang)

        code, modifier = lang.split("@", 2)
        modifier ? "#{code}.UTF-8@#{modifier}" : "#{code}.UTF-8"
      end

      # YaST language code of a UTF-8 locale name (reverse of {locale_for})
      def lang_for(locale)
        locale.sub(/\.UTF-8/i, "")
      end

      # @return [Array<String>] YaST codes of every UTF-8 locale glibc offers
      def available
        supported_utf8.keys
      end

      # Names of a language, from the glibc locale definition: English name
      # (LC_IDENTIFICATION) and name in the language itself (LC_ADDRESS)
      #
      # @return [Hash{Symbol => String}] :english ("French (Belgium)") and
      #   :native ("français (Belgique)", the English name if unknown)
      def names(lang)
        fields = locale_fields(lang)
        # variant of the locale, shown with the country: "Catalan (Spain, valencia)"
        modifier = lang[/@(.+)\z/, 1]
        english = [fields["language"], [fields["territory"], modifier].compact.join(", ")]
        native = [fields["lang_name"], [fields["country_name"], modifier].compact.join(", ")]
        english_name = name_of(*english) || lang
        native_name = name_of(*native)&.sub(/\A\p{Ll}/, &:upcase)
        { english: english_name, native: native_name || english_name }
      end

      # Letters that do not split into a base letter and an accent
      ASCII_LETTERS = {
        "ß" => "ss", "æ" => "ae", "Æ" => "AE", "œ" => "oe", "Œ" => "OE", "ø" => "o", "Ø" => "O",
        "ł" => "l", "Ł" => "L", "đ" => "d", "Đ" => "D", "ð" => "d", "Ð" => "D", "þ" => "th",
        "Þ" => "Th", "ı" => "i", "ŋ" => "ng", "Ŋ" => "Ng", "ħ" => "h", "Ħ" => "H"
      }.freeze

      # A name in plain ASCII, for the text mode where the console font may
      # miss letters (YaST's own "Francais"): accents removed. Only for names
      # in the Latin alphabet.
      #
      # @return [String, nil] nil when the name has other letters
      def ascii_name(name)
        ascii = name.unicode_normalize(:nfkd).gsub(/\p{Mn}/, "")
        ascii = ascii.gsub(/[#{ASCII_LETTERS.keys.join}]/, ASCII_LETTERS)
        ascii.ascii_only? ? ascii : nil
      end

      # Time zone of the country of a language, from Debian's zone.tab (first
      # zone of the country: "fr_BE" => "Europe/Brussels")
      #
      # @return [String, nil]
      def timezone(lang)
        country = lang[/\A[a-z]+_([A-Z]{2})/, 1]
        return nil unless country

        zones[country]
      end

      # @return [Array<String>] YaST codes of the UTF-8 locales enabled in
      #   /etc/locale.gen
      def enabled(file = LOCALE_GEN)
        return [] unless ::File.exist?(file)

        ::File.readlines(file).each_with_object([]) do |line, langs|
          next unless line =~ /\A\s*(\S+)\s+UTF-8\s*\z/

          langs << lang_for(Regexp.last_match(1))
        end
      end

      # @return [Boolean] whether glibc can generate the locale of a language
      def supported?(lang)
        supported_utf8.key?(lang.sub(/\.[^@]*/, ""))
      end

      # Enables the locales of the given languages and disables the removed
      # ones in /etc/locale.gen, then runs locale-gen if anything changed.
      #
      # @param langs [Array<String>] languages to generate
      # @param removed [Array<String>] languages to stop generating
      # @return [Array<String>] languages glibc does not support (not written)
      def write(langs, removed: [], file: LOCALE_GEN)
        unsupported = langs.reject { |l| supported?(l) }
        wanted = (langs - unsupported).map { |l| locale_for(l) }
        unwanted = (removed - langs).map { |l| locale_for(l) }

        lines = ::File.exist?(file) ? ::File.readlines(file) : []
        changed = false
        wanted.each do |locale|
          entry = "#{locale} UTF-8"
          index = lines.index { |l| l =~ /\A#?\s*#{Regexp.escape(entry)}\s*\z/ }
          if index.nil?
            lines << "#{entry}\n"
            changed = true
          elsif lines[index].start_with?("#")
            lines[index] = "#{entry}\n"
            changed = true
          end
        end
        unwanted.each do |locale|
          lines.each_with_index do |line, index|
            next unless line =~ /\A\s*#{Regexp.escape(locale)}\s+UTF-8\s*\z/

            lines[index] = "# #{line.strip}\n"
            changed = true
          end
        end

        if changed
          log.info "locales: generate #{wanted}, remove #{unwanted}"
          ::File.write(file, lines.join)
          Yast::Execute.on_target!("locale-gen")
        end
        unsupported
      end

    private

      # @return [Hash{String => String}] YaST code => name of the UTF-8 locales
      def supported_utf8
        @supported_utf8 ||= if ::File.exist?(SUPPORTED)
          ::File.readlines(SUPPORTED).each_with_object({}) do |line, map|
            name, charset = line.split
            map[lang_for(name)] = name if charset == "UTF-8"
          end
        else
          {}
        end
      end

      # @return [Hash{String => String}] values of a glibc locale definition
      def locale_fields(lang)
        file = ::File.join(LOCALES_DIR, lang)
        return {} unless ::File.exist?(file)

        ::File.foreach(file, encoding: "UTF-8").each_with_object({}) do |line, fields|
          next unless line =~ /\A(language|territory|lang_name|country_name)\s+"(.*)"/

          fields[Regexp.last_match(1)] ||= decode(Regexp.last_match(2))
        end
      rescue ArgumentError, EncodingError
        {}
      end

      # glibc writes non-ASCII letters as <U00E7>
      def decode(text)
        text.gsub(/<U([0-9A-Fa-f]{4,6})>/) { [Regexp.last_match(1).hex].pack("U") }
      end

      def name_of(language, country)
        return nil if language.nil? || language.empty?

        country = country.to_s.sub(/\A, /, "")
        country.empty? ? language : "#{language} (#{country})"
      end

      def zones
        @zones ||= if ::File.exist?(ZONE_TAB)
          ::File.foreach(ZONE_TAB).each_with_object({}) do |line, map|
            next if line.start_with?("#")

            country, _coordinates, zone = line.split("\t")
            map[country] ||= zone.strip if zone
          end
        else
          {}
        end
      end

      public

      # forget the cached files (tests)
      def reset
        @supported_utf8 = nil
        @zones = nil
      end
    end
  end
end
