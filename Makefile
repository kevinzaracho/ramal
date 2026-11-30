.PHONY: app run install test icon clean

# Compila y arma build/SimpleGit.app
app:
	@scripts/build-app.sh

# Compila y la abre
run: app
	@open build/SimpleGit.app

# La copia a /Applications (cierra la que esté abierta)
install: app
	@osascript -e 'tell application id "local.simplegit.SimpleGit" to quit' >/dev/null 2>&1 || true
	@sleep 1
	@rm -rf /Applications/SimpleGit.app
	@ditto build/SimpleGit.app /Applications/SimpleGit.app
	@echo "✓ Instalada en /Applications/SimpleGit.app"

test:
	@SDKROOT=$${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk} swift test

# Vuelve a dibujar el ícono
icon:
	@rm -f Resources/AppIcon.icns
	@scripts/make-icns.sh

clean:
	@rm -rf .build build
