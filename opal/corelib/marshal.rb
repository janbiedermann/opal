require 'corelib/marshal/read_buffer'
require 'corelib/marshal/write_buffer'

module ::Marshal
  MAJOR_VERSION = 4
  MINOR_VERSION = 8

  class << self
    def dump(object, port_or_limit = nil, line_length = nil)
      # CRuby's rb_marshal_dump: the 2nd argument is the depth limit when
      # it is an Integer (and no 3rd argument follows), otherwise the IO
      # port; a non-IO port answers the GetWriteIO TypeError
      limit = nil
      port = port_or_limit
      if line_length.nil? && Integer === port_or_limit
        port = nil
        limit = port_or_limit
      end

      buffer = self::WriteBuffer.new(object, limit).write
      return buffer if port.nil? && line_length.nil?

      raise ::TypeError, 'instance of IO needed' unless port.respond_to?(:write)
      port.binmode if port.respond_to?(:binmode)
      port.write(buffer)
      port
    end

    def load(marshaled)
      self::ReadBuffer.new(marshaled).read
    end

    alias restore load
  end
end
