# 顶层聚合工程：主注入 dylib（SpringBoard）+ 控制中心模块 bundle
PT_VERSION := $(shell awk '/^Version:/{print $$2; exit}' $(CURDIR)/control)
export PT_VERSION

TARGET := iphone:clang:16.5:15.0
THEOS_PACKAGE_SCHEME := roothide
FINALPACKAGE = 1
ARCHS = arm64 arm64e

SUBPROJECTS += Tweak CCModule

include $(THEOS)/makefiles/common.mk
include $(THEOS_MAKE_PATH)/aggregate.mk
