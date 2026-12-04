# frozen_string_literal: true

module SafeExec
  module Matcher
    def self.normalize(v)
      case v
      when Proc   then v
      when Regexp then ->(x) { v.match?(x) }
      when Array  then ->(x) { v.include?(x) }
      when nil    then ->(_) { true }
      else             ->(x) { v.to_s == x }
      end
    end
  end

  class OptionDef
    attr_reader :flags, :required, :repeat, :matcher, :raw_value, :description

    def initialize(*flags, required: false, repeat: false, value: nil, description: nil)
      @flags = flags
      @required = required
      @repeat = repeat
      @raw_value = value
      @matcher = Matcher.normalize(value)
      @description = description
    end

    def takes_arg?
      flags.last.match?(/\s[A-Z]+\z/)
    end
  end

  class PositionalDef
    attr_reader :required, :repeat, :matcher, :raw_value, :description

    def initialize(required: false, repeat: false, value: nil, description: nil)
      @required = required
      @repeat = repeat
      @raw_value = value
      @matcher = Matcher.normalize(value)
      @description = description
    end
  end

  class StdinDef
    attr_reader :required, :description

    def initialize(required: false, description: nil)
      @required = required
      @description = description
    end
  end
end
