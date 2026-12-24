THEOS ?= $(HOME)/theos
TARGET := iphone:clang:9.3:6.0
ARCHS := armv7
INSTALL_TARGET_PROCESSES := SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME := AISiri6

AISiri6_FILES := src/Tweak.x \
                 src/AISiriPrefs.m \
                 src/MbedHTTPSClient.m \
                 src/OpenAIClient.m \
                 src/AISiriAudioManager.m \
                 src/AISiriDeviceTools.m

AISiri6_CFLAGS := -fobjc-arc -Ideps/mbedtls-3.6.2/include -Isrc -Wno-deprecated-declarations
AISiri6_FRAMEWORKS := Foundation UIKit AVFoundation AudioToolbox CoreGraphics CoreMedia
AISiri6_LDFLAGS := deps/mbedtls-3.6.2/library/libmbedtls.a \
                   deps/mbedtls-3.6.2/library/libmbedx509.a \
                   deps/mbedtls-3.6.2/library/libmbedcrypto.a

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += aisiri6prefs
include $(THEOS_MAKE_PATH)/aggregate.mk
