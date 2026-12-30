#ifndef RUBY_GBA_EMULATOR_EXT_H
#define RUBY_GBA_EMULATOR_EXT_H

#include <ruby.h>
#ifdef _MSC_VER
/* Ruby names ssize_t with a macro, and mGBA's headers declare the type of that name for Microsoft's
 * compiler. The type they declare is the one the macro named. */
#undef ssize_t
/* mGBA's headers check the size of their saved states with C11's static_assert, which Microsoft's
 * compiler has only in its newer versions. The same check as it was written before C11: an array
 * whose size no compiler takes where the condition is false. */
#define static_assert(condition, message) extern char mgba_size_check[(condition) ? 1 : -1]
#endif
/* FIRST, BEFORE ANY OTHER mGBA HEADER. This is the record of how the installed library was
 * actually built, and several of mGBA's structs change SHAPE with it — the core object
 * grows five function pointers when the debugger is compiled in. Nothing else in the
 * installed headers includes it, so without this line we compile against a different struct
 * from the one the library uses, and every field past that point sits at the wrong offset.
 * Reading it here rather than naming the flags ourselves means we match whatever that
 * library was configured with instead of guessing. */
#include <mgba/flags.h>
#include <mgba/core/core.h>
#include <mgba/core/config.h>
#include <mgba/core/directories.h>
#include <mgba/core/log.h>
#include <mgba-util/vfs.h>
#include <mgba/internal/gba/bios.h>
#include <mgba/internal/gba/gba.h>
#include <mgba/internal/gba/io.h>
#include <mgba/internal/gba/renderers/video-software.h>
#include <mgba/internal/gba/renderers/proxy.h>
#include <mgba/feature/video-logger.h>
#include <mgba/core/mem-search.h>
#include <mgba/core/version.h>
#include <mgba/debugger/debugger.h>
#ifdef _MSC_VER
/* mGBA's headers point snprintf at Microsoft's _snprintf, which neither ends a cut line with a
 * zero nor counts what did not fit. Back to the one Ruby gives. */
#undef snprintf
#define snprintf ruby_snprintf
/* These two are numbers in libmgba's data rather than functions. Microsoft's linker reaches data in
 * a DLL through the name the import library gives its address: __imp_ and then its own name. */
extern const uint32_t *const __imp_GBA_BIOS_CHECKSUM;
extern const uint32_t *const __imp_GBA_DS_BIOS_CHECKSUM;
#define GBA_BIOS_CHECKSUM (*__imp_GBA_BIOS_CHECKSUM)
#define GBA_DS_BIOS_CHECKSUM (*__imp_GBA_DS_BIOS_CHECKSUM)
#endif

extern VALUE mRubyGBAEmulator;

void Init_ruby_gba_emulator_ext(void);

#endif /* RUBY_GBA_EMULATOR_EXT_H */
