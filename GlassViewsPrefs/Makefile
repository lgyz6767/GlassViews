include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = GlassViewsPrefs

GlassViewsPrefs_FILES = GVListController.m
GlassViewsPrefs_INSTALL_PATH = /Library/PreferenceBundles
GlassViewsPrefs_FRAMEWORKS = UIKit
GlassViewsPrefs_PRIVATE_FRAMEWORKS = Preferences
GlassViewsPrefs_LDFLAGS += -undefined dynamic_lookup -Wl,-platform_version,ios,15.0,15.0
GlassViewsPrefs_CFLAGS = -fobjc-arc -Wno-deprecated-declarations

include $(THEOS_MAKE_PATH)/bundle.mk
