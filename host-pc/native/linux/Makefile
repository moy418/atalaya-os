# Builds the native Linux helper. Needs: gcc, pkg-config, wayland-scanner, ffmpeg (libavcodec, libswscale).
PROTOS = wlr-screencopy-unstable-v1 wlr-virtual-pointer-unstable-v1
GEN = $(foreach p,$(PROTOS),build/$(p)-client-protocol.h build/$(p)-protocol.c)
PKGS = wayland-client libavcodec libavutil libswscale
CFLAGS += -O2 -Wall -Wno-unused-parameter -Ibuild $(shell pkg-config --cflags $(PKGS))
LDLIBS += $(shell pkg-config --libs $(PKGS))

all: ../../bin/atalaya-helper

build/%-client-protocol.h: protocols/%.xml
	@mkdir -p build
	wayland-scanner client-header $< $@

build/%-protocol.c: protocols/%.xml
	@mkdir -p build
	wayland-scanner private-code $< $@

../../bin/atalaya-helper: atalaya-helper.c $(GEN)
	@mkdir -p ../../bin
	$(CC) $(CFLAGS) -o $@ atalaya-helper.c $(filter %.c,$(GEN)) $(LDLIBS)

clean:
	rm -rf build ../../bin/atalaya-helper

.PHONY: all clean
