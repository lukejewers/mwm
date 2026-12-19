CC          := swiftc
SWIFTFLAGS  := -O -whole-module-optimization
TARGET      := mwm
SRCS        := $(wildcard Sources/*.swift)
PLIST       := com.user.mwm.plist
AGENT_DIR   := $(HOME)/Library/LaunchAgents
BINARY_DEST := /usr/local/bin/$(TARGET)
CURR_DIR    := $(HOME)/projects/mwm

.PHONY: all install uninstall clean restart

all: $(TARGET)

$(TARGET): $(SRCS)
	$(CC) $(SWIFTFLAGS) $(SRCS) -o $(TARGET)

install: $(TARGET)
	@echo "Stopping existing agent..."
	-launchctl unload $(AGENT_DIR)/$(PLIST) 2>/dev/null || true

	@echo "Installing binary..."
	sudo cp -f $(TARGET) $(BINARY_DEST)

	@echo "Symlinking..."
	ln -sf $(CURR_DIR)/$(PLIST) $(AGENT_DIR)

	@echo "Resetting TCC permissions..."
	-tccutil reset Accessibility $(BINARY_DEST) 2>/dev/null || true

	@echo "Loading agent..."
	launchctl load $(AGENT_DIR)/$(PLIST)
	@echo "Installation complete. Please re-enable mwm in System Settings if prompted."

uninstall:
	-launchctl unload $(AGENT_DIR)/$(PLIST) 2>/dev/null || true
	-tccutil reset Accessibility $(BINARY_DEST) 2>/dev/null || true
	sudo rm -f $(BINARY_DEST)
	@echo "Uninstalled and privacy records cleared."

clean:
	rm -f $(TARGET)

restart:
	launchctl unload $(AGENT_DIR)/$(PLIST)
	launchctl load $(AGENT_DIR)/$(PLIST)
