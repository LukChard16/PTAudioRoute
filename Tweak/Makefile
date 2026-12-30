include $(THEOS)/makefiles/common.mk

TWEAK_NAME = PTAudioRoute
PTAudioRoute_FILES = Tweak.xm ../Shared/PTCore.m
PTAudioRoute_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-unused-function -Wno-unused-variable -Wno-objc-method-access -Wno-nullability-completeness
PTAudioRoute_CFLAGS += -I$(CURDIR)/../Shared
PTAudioRoute_CFLAGS += -DPT_VERSION='"$(PT_VERSION)"'
PTAudioRoute_FRAMEWORKS = Foundation UIKit
PTAudioRoute_LDFLAGS = -Wl,-undefined,dynamic_lookup -Wl,-fixup_chains

include $(THEOS_MAKE_PATH)/tweak.mk
