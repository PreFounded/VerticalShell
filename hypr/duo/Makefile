# VerticalShell Duo fold. Use ./install.sh (builds, installs, links the loader); `make` alone only builds duo.so here.
CXX      ?= g++
CXXFLAGS ?= -O2
PKGS      = hyprland pixman-1 libdrm pangocairo libinput wayland-server xkbcommon
DEST      = $(HOME)/.local/share/verticalshell/duo

# build to a temp file, then rename: never overwrite a .so Hyprland has loaded
duo.so: main.cpp book.hpp shaders.hpp
	$(CXX) -shared -fPIC --no-gnu-unique -std=c++26 $(CXXFLAGS) main.cpp -o duo.so.tmp $$(pkg-config --cflags $(PKGS)) -lGLESv2
	mv -f duo.so.tmp duo.so

install: duo.so
	mkdir -p $(DEST)
	cp duo.so $(DEST)/duo.so.new && mv -f $(DEST)/duo.so.new $(DEST)/duo.so

clean:
	rm -f duo.so duo.so.tmp

.PHONY: install clean
