class PlatformGuard < SpecGuard
  HOST_OS = ENV['OPAL_PLATFORM_NAME']
  # Opal's pack/unpack model an LP64 platform: rbconfig/sizeof declares
  # void* and long as 8 bytes, and j/J and the long family pack and unpack
  # 64-bit words. Keep the guard pointed at that (Integer#size answers 4).
  POINTER_SIZE = ENV['OPAL_POINTER_SIZE'] || (require 'rbconfig/sizeof'; RbConfig::SIZEOF["void*"] * 8)
end
