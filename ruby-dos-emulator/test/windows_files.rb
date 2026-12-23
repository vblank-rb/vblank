# frozen_string_literal: true

require "fiddle"

# States of a file that only Windows has, for the tests of how the gem meets them. It loads nothing on any
# other system.
module WindowsFiles
  DELETE_ACCESS = 0x0001_0000
  SHARE_ALL = 7
  OPEN_ALWAYS = 4
  OPEN_EXISTING = 3
  READ_ACCESS = 0x8000_0000
  FILE_DISPOSITION_INFO = 4
  POINTER = Fiddle::TYPE_VOIDP
  NUMBER = -Fiddle::TYPE_INT # a DWORD
  INVALID_HANDLE = (1 << (Fiddle::SIZEOF_VOIDP * 8)) - 1

  module_function

  # Marks the file at +path+, made if it is not there, to be deleted, and holds it open. Until what comes
  # back is called, the name is still there and nothing can open it.
  def mark_delete_pending(path)
    handle = open_handle(path, DELETE_ACCESS, SHARE_ALL, OPEN_ALWAYS)
    mark = kernel_function("SetFileInformationByHandle", [POINTER, NUMBER, POINTER, NUMBER], NUMBER)
    marked = mark.call(handle, FILE_DISPOSITION_INFO, [1].pack("C"), 1)
    raise "Windows would not mark #{path} to be deleted" if marked.zero?

    -> { close_handle(handle) }
  end

  # Holds the file at +path+ open and shares it with nobody. Until what comes back is called, nothing can
  # read it.
  def hold_unshared(path)
    handle = open_handle(path, READ_ACCESS, 0, OPEN_EXISTING)

    -> { close_handle(handle) }
  end

  def open_handle(path, access, sharing, disposition)
    create = kernel_function("CreateFileW", [POINTER, NUMBER, NUMBER, POINTER, NUMBER, NUMBER, POINTER], POINTER)
    handle = create.call("#{path}\0".encode(Encoding::UTF_16LE), access, sharing, nil, disposition, 0, nil)
    raise "Windows would not open #{path}" if handle.to_i == INVALID_HANDLE

    handle
  end

  def close_handle(handle) = kernel_function("CloseHandle", [POINTER], NUMBER).call(handle)

  def kernel_function(name, arguments, result)
    Fiddle::Function.new(Fiddle.dlopen("kernel32.dll")[name], arguments, result)
  end
end
