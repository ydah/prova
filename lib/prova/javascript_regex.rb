# frozen_string_literal: true

require "playwright"

module Prova
  # The client sends the source of a Regexp to the browser as it is. JavaScript reads \A as the letter A,
  # so the pattern never matched, and an expectation such as not_to have_text(/\AError/) always passed.
  module JavaScriptRegex
    TOKEN = /\(\?<[^=!>]+>|\\k<[^>]+>|\\u\{[^}]*\}|\\.|\[:|&&|\(\?[imx-]+[:)]|\{\d+(?:,\d*)?\}|\{,\d+\}|./m
    # What \b takes for a part of a word in Ruby. In JavaScript it knows only ASCII.
    WORD = "[\\p{Alphabetic}\\p{M}\\p{Nd}\\p{Pc}]"
    SAME = {
      "\\A" => "(?<![\\s\\S])", "\\z" => "(?![\\s\\S])", "\\Z" => "(?=\\n?(?![\\s\\S]))",
      "\\b" => "(?:(?<=#{WORD})(?!#{WORD})|(?<!#{WORD})(?=#{WORD}))",
      "\\B" => "(?:(?<=#{WORD})(?=#{WORD})|(?<!#{WORD})(?!#{WORD}))",
      "\\h" => "[0-9a-fA-F]", "\\H" => "[^0-9a-fA-F]", "(?-mix:" => "(?:",
      "{" => "\\{", "}" => "\\}", "]" => "\\]"
    }.freeze
    # JavaScript gives these another meaning, or does not have them.
    MISSING = /\A(?:\\[aegGKORXpPyY]|\(\?(?!<|-mix:|-?i:).+)\z/m
    NOT_IN_CLASS = ["\\H", "[:", "[", "&&"].freeze

    def initialize(regexp)
      super
      @source = translate(regexp)
      # Without this flag, JavaScript takes an emoji for two characters.
      @flag += "u"
    end

    private

    def translate(regexp)
      extended = regexp.options.anybits?(Regexp::EXTENDED)
      in_class = comment = false
      regexp.source.gsub(TOKEN) do |token|
        if comment
          comment = !token.end_with?("\n")
          next ""
        end
        raise_missing(token, regexp) if token.match?(MISSING) || (in_class && NOT_IN_CLASS.include?(token))
        # The spaces of a Regexp inside an extended one count.
        raise_missing(token, regexp) if extended && token == "(?-mix:"

        if in_class
          in_class = token != "]"
          next token == "\\h" ? "0-9a-fA-F" : escape(token, "-")
        end
        in_class = token == "["
        comment = extended && token == "#"
        next "" if comment || (extended && token.match?(/\A\s\z/))

        SAME.fetch(token) { escape(token) }
      end
    end

    # With the flag, JavaScript refuses a backslash that has no effect.
    def escape(token, kept = "")
      case token
      when /\A\\u\{/ then token[3..-2].split.map { |code| "\\u{#{code}}" }.join
      when /\A\{,/ then "{0#{token[1..]}"
      # Playwright takes these for a part of the selector around the regexp.
      when %r{\A\\?['"`>/]\z} then format("\\x%02x", token[-1].ord)
      when /\A\\[^a-zA-Z0-9]\z/ then "^$\\.*+?()[]{}|#{kept}".include?(token[1]) ? token : token[1]
      else token
      end
    end

    def raise_missing(token, regexp)
      raise ArgumentError, "The browser matches #{regexp.inspect} as JavaScript, which does not have #{token} of Ruby"
    end
  end
  Playwright::JavaScript::Regex.prepend(JavaScriptRegex)
end
