TARGET := iphone:clang:9.3:6.0
ARCHS := armv7

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME := AISiri6Prefs

AISiri6Prefs_FILES := AISiri6RootListController.m
AISiri6Prefs_FRAMEWORKS := UIKit Foundation
AISiri6Prefs_PRIVATE_FRAMEWORKS := Preferences
AISiri6Prefs_INSTALL_PATH := /Library/PreferenceBundles
AISiri6Prefs_CFLAGS := -fobjc-arc -Wno-deprecated-declarations

include $(THEOS_MAKE_PATH)/bundle.mk

internal-stage::
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences$(ECHO_END)
	$(ECHO_NOTHING)cp entry.plist $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/AISiri6.plist$(ECHO_END)
