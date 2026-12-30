include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = PTAudioRouteCC
PTAudioRouteCC_FILES = PTAudioRouteModule.m ../Shared/PTCore.m
PTAudioRouteCC_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-unused-function -Wno-unused-variable -Wno-objc-method-access -Wno-nullability-completeness
PTAudioRouteCC_CFLAGS += -I$(CURDIR)/../Shared
PTAudioRouteCC_CFLAGS += -DPT_VERSION='"$(PT_VERSION)"'
PTAudioRouteCC_FRAMEWORKS = UIKit Foundation
PTAudioRouteCC_LDFLAGS = -Wl,-undefined,dynamic_lookup -Wl,-fixup_chains
PTAudioRouteCC_INSTALL_PATH = /Library/ControlCenter/Bundles

include $(THEOS_MAKE_PATH)/bundle.mk
