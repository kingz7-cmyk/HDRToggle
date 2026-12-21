APP := HDRToggle

.PHONY: app install clean

app:
	./scripts/build-app.sh

install: app
	./scripts/install.command

clean:
	rm -rf build
