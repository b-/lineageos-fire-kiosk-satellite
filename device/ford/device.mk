#
# What the Fire 7 (2015, ford) gets on top of Yanny57's ford tree.
# stage-ford.sh copies device/ford/ to device/kiosk-satellite/ford in the tree.
#

# The network name EchoService gives the tablet: fire-7-ks and the end of its
# serial.
PRODUCT_SYSTEM_DEFAULT_PROPERTIES += \
    ro.echo.hostname=fire-7-ks

# Media volume 10 of 15 on a fresh install, which Kiosk Satellite shows as 70%.
PRODUCT_PROPERTY_OVERRIDES += \
    ro.config.media_vol_default=10

# The build machine adb key, so a test build accepts adb from it without a
# tap on the screen (userdebug builds only). Remove for an image to keep.
PRODUCT_ADB_KEYS := device/kiosk-satellite/ford/adb_keys
