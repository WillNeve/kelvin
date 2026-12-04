#ifndef UVC_H
#define UVC_H

#include <stdint.h>

// UVC class-specific requests
#define UVC_SET_CUR 0x01
#define UVC_GET_CUR 0x81
#define UVC_GET_MIN 0x82
#define UVC_GET_MAX 0x83
#define UVC_GET_RES 0x84
#define UVC_GET_DEF 0x87

typedef struct UVCDevice {
    uint16_t vid;
    uint16_t pid;
    uint32_t location;
    char name[128];
    uint8_t vcInterface;     // VideoControl interface number
    uint8_t processingUnit;  // unit ID for brightness/saturation/white balance...
    uint8_t cameraTerminal;  // terminal ID for zoom/pan/tilt...
    void *dev;               // IOUSBDeviceInterface **
} UVCDevice;

// Opens every connected UVC camera, returns how many were written to `out`.
int uvc_open_all(UVCDevice **out, int max);
void uvc_close(UVCDevice *d);
const char *uvc_name(const UVCDevice *d);

// Both return 0 on success, an IOReturn code otherwise.
int uvc_get(UVCDevice *d, uint8_t unit, uint8_t selector, uint8_t request, void *buf, uint16_t len);
int uvc_set(UVCDevice *d, uint8_t unit, uint8_t selector, const void *buf, uint16_t len);

#endif
