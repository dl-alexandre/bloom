# Linux OTP 28.5 / 29.1.2, in a clean configured build, with a fresh release root:
#   make -j1 release RELEASE_ROOT=/absolute/path MAKEFILES=/absolute/path/to/scripts/otp-sctp.mk
#   (cd /absolute/path && ./Install -minimal "$PWD")
# Then run scripts/otp.sh /absolute/path VM DIRECTORY as usual.
# Use an absolute path to this file (GNU make ignores missing MAKEFILES).
# Before packaging, check for erts-*/bin/sctp_configured in the finished
# release. Discard incomplete releases. Only dynamic SCTP or disabled builds.
# Hook the same ERTS release_spec that installs beam.smp. The outer dispatch
# Makefile has no EMULATOR_EXECUTABLE. Never look for a config beside an install.
ifeq ($(CURDIR),$(ERL_TOP)/erts/emulator)
ifneq ($(filter release_spec,$(MAKECMDGOALS)),)
.PHONY: bleam-sctp all
release_spec: bleam-sctp
bleam-sctp: export bleam_lib = $(LIBSCTP)
bleam-sctp: all
	@set -eu; \
	case '$(TARGET):$(EMULATOR_EXECUTABLE)' in *-linux-*:beam.smp) ;; *) exit 0 ;; esac; \
	dir='$(ERL_TOP)/erts/$(TARGET)'; bin='$(RELSYSDIR)/bin'; \
	conf="$$dir/config.h"; obj='$(OBJDIR)/inet_drv.o'; \
	fail() { echo "Cannot verify SCTP build in $$conf" >&2; exit 1; }; \
	test -f "$$conf" && test ! -L "$$conf" && test -f "$$obj" && test ! "$$conf" -nt "$$obj" || fail; \
	grep '^#define ERTS_EMU_CMDLINE_FLAGS ' "$$conf" | grep -Fq -- "-I$$dir " || fail; \
	test "$$(grep HAVE_LIBSCTP "$$conf")" = '/* #undef HAVE_LIBSCTP */' || fail; \
	case "$$(grep HAVE_SCTP_H "$$conf"):$$bleam_lib" in \
	    '#define HAVE_SCTP_H 1:libsctp.so.1') enabled=yes ;; \
	    '/* #undef HAVE_SCTP_H */:') enabled=no ;; \
	    *) fail ;; \
	esac; \
	mkdir -p '$(RELSYSDIR)'; mkdir "$$bin"; \
	touch "$$bin/sctp_configured"; \
	if test "$$enabled" = yes; then touch "$$bin/sctp_inet"; fi
endif
endif
