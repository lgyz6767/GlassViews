TARGET := iphone:clang:15.6:15.0
ARCHS := arm64
THEOS_PACKAGE_SCHEME := rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = GlassViews
GlassViews_FILES = GlassViews.xm
GlassViews_CFLAGS = -fobjc-arc -fvisibility=default -Wno-deprecated-declarations
GlassViews_FRAMEWORKS = UIKit QuartzCore
GlassViews_LDFLAGS = -lsubstrate -Wl,-platform_version,ios,15.0,15.0

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += GlassViewsPrefs
include $(THEOS_MAKE_PATH)/aggregate.mk


