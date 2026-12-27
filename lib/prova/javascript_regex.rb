# frozen_string_literal: true

require "playwright"

module Prova
  # The client sends the source of a Regexp to the browser as it is. JavaScript reads \A as the letter A,
  # so the pattern never matched, and an expectation such as not_to have_text(/\AError/) always passed.
  module JavaScriptRegex
    TOKEN = /\\.|\[:|&&|\(\?-mix:|\{,(?=\d+\})|./m
    SAME = {
      "\\A" => "(?<![\\s\\S])", "\\z" => "(?![\\s\\S])", "\\Z" => "(?=\\n?(?![\\s\\S]))",
      "\\h" => "[0-9a-fA-F]", "\\H" => "[^0-9a-fA-F]", "(?-mix:" => "(?:", "{," => "{0,"
    }.freeze
    # JavaScript gives these another meaning without an error.
    MISSING = /\A\\[aeGKORXpPyY]\z/
    NOT_IN_CLASS = ["\\H", "[:", "[", "&&"].freeze

    def initialize(regexp)
      super
      @source = translate(regexp)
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
          next token == "\\h" ? "0-9a-fA-F" : token
        end
        in_class = token == "["
        comment = extended && token == "#"
        next "" if comment || (extended && token.match?(/\A\s\z/))

        SAME.fetch(token, token)
      end
    end

    def raise_missing(token, regexp)
      raise ArgumentError, "The browser matches #{regexp.inspect} as JavaScript, which does not have #{token} of Ruby"
    end
  end
  Playwright::JavaScript::Regex.prepend(JavaScriptRegex)
end
