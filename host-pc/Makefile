# make            build the native Linux helper (bin/atalaya-helper) and the venv
# make check      tests + pyflakes + mypy (Linux and Windows views)
# make install    install and start the systemd user service
VENV = .venv/bin

all: bin/atalaya-helper .venv

bin/atalaya-helper: native/linux/atalaya-helper.c
	$(MAKE) -C native/linux

.venv:
	python3 -m venv .venv
	$(VENV)/pip install -q -r requirements.txt pytest pyflakes mypy

# Tests only (no native helper needed): make test
test: .venv
	$(VENV)/python -m pytest -q tests

check: .venv
	$(VENV)/python -m pytest -q tests
	$(VENV)/python -m pyflakes atalaya_host tests tools/test_viewer.py
	$(VENV)/python -m mypy --ignore-missing-imports --no-error-summary atalaya_host | grep -v backends/windows.py || true
	$(VENV)/python -m mypy --ignore-missing-imports --no-error-summary --platform win32 atalaya_host | grep -v backends/linux/ || true

install: all
	$(VENV)/python -m atalaya_host init-config
	mkdir -p $(HOME)/.config/systemd/user
	sed "s|@REPO@|$(CURDIR)|g" systemd/atalaya-os-host.service > $(HOME)/.config/systemd/user/atalaya-os-host.service
	systemctl --user daemon-reload
	systemctl --user enable --now atalaya-os-host.service

uninstall:
	-systemctl --user disable --now atalaya-os-host.service
	rm -f $(HOME)/.config/systemd/user/atalaya-os-host.service
	systemctl --user daemon-reload

.PHONY: all check test install uninstall
