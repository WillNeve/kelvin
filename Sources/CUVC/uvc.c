#include "uvc.h"

#include <stdlib.h>
#include <string.h>
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/usb/IOUSBLib.h>

#define USB_CLASS_VIDEO 0x0E
#define USB_SUBCLASS_VIDEOCONTROL 0x01
#define DESC_INTERFACE 0x04
#define DESC_CS_INTERFACE 0x24
#define VC_INPUT_TERMINAL 0x02
#define VC_PROCESSING_UNIT 0x05
#define ITT_CAMERA 0x0201

typedef IOUSBDeviceInterface320 **DeviceRef;

static int get_int(io_registry_entry_t entry, CFStringRef key, int64_t *out) {
    CFTypeRef v = IORegistryEntryCreateCFProperty(entry, key, kCFAllocatorDefault, 0);
    if (!v) return 0;
    int ok = CFGetTypeID(v) == CFNumberGetTypeID() && CFNumberGetValue(v, kCFNumberSInt64Type, out);
    CFRelease(v);
    return ok;
}

// Walks the configuration descriptor to find the unit/terminal IDs on the VideoControl interface.
static void parse_descriptors(UVCDevice *d, DeviceRef dev) {
    IOUSBConfigurationDescriptorPtr cfg = NULL;
    if ((*dev)->GetConfigurationDescriptorPtr(dev, 0, &cfg) != kIOReturnSuccess || !cfg) return;

    const uint8_t *p = (const uint8_t *)cfg;
    const uint8_t *end = p + USBToHostWord(cfg->wTotalLength);
    int inVideoControl = 0;
    while (p + 2 <= end && p[0] >= 2 && p + p[0] <= end) {
        uint8_t len = p[0], type = p[1];
        if (type == DESC_INTERFACE && len >= 9) {
            inVideoControl = p[5] == USB_CLASS_VIDEO && p[6] == USB_SUBCLASS_VIDEOCONTROL && p[2] == d->vcInterface;
        } else if (type == DESC_CS_INTERFACE && inVideoControl && len >= 4) {
            if (p[2] == VC_PROCESSING_UNIT && !d->processingUnit) {
                d->processingUnit = p[3];
            } else if (p[2] == VC_INPUT_TERMINAL && len >= 6 && (p[4] | p[5] << 8) == ITT_CAMERA && !d->cameraTerminal) {
                d->cameraTerminal = p[3];
            }
        }
        p += len;
    }
}

static UVCDevice *open_device(io_service_t usbDevice, uint8_t vcInterface) {
    IOCFPlugInInterface **plugin = NULL;
    SInt32 score = 0;
    if (IOCreatePlugInInterfaceForService(usbDevice, kIOUSBDeviceUserClientTypeID, kIOCFPlugInInterfaceID,
                                          &plugin, &score) != kIOReturnSuccess || !plugin) {
        return NULL;
    }
    DeviceRef dev = NULL;
    (*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID320), (LPVOID *)&dev);
    (*plugin)->Release(plugin);
    if (!dev) return NULL;

    UVCDevice *d = calloc(1, sizeof(UVCDevice));
    d->dev = dev;
    d->vcInterface = vcInterface;

    int64_t v = 0;
    if (get_int(usbDevice, CFSTR("idVendor"), &v)) d->vid = (uint16_t)v;
    if (get_int(usbDevice, CFSTR("idProduct"), &v)) d->pid = (uint16_t)v;
    if (get_int(usbDevice, CFSTR("locationID"), &v)) d->location = (uint32_t)v;
    // Old cameras often have no product string; fall back to the USB IDs.
    snprintf(d->name, sizeof(d->name), "USB Camera %04x:%04x", d->vid, d->pid);
    CFTypeRef product = IORegistryEntryCreateCFProperty(usbDevice, CFSTR("USB Product Name"), kCFAllocatorDefault, 0);
    if (product) {
        if (CFGetTypeID(product) == CFStringGetTypeID()) {
            CFStringGetCString(product, d->name, sizeof(d->name), kCFStringEncodingUTF8);
        }
        CFRelease(product);
    }

    parse_descriptors(d, dev);
    return d;
}

int uvc_open_all(UVCDevice **out, int max) {
    io_iterator_t it = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostInterface"), &it) != KERN_SUCCESS) {
        return 0;
    }
    int count = 0;
    io_service_t intf;
    while ((intf = IOIteratorNext(it))) {
        int64_t cls = 0, sub = 0, num = 0;
        if (count < max
            && get_int(intf, CFSTR("bInterfaceClass"), &cls) && cls == USB_CLASS_VIDEO
            && get_int(intf, CFSTR("bInterfaceSubClass"), &sub) && sub == USB_SUBCLASS_VIDEOCONTROL
            && get_int(intf, CFSTR("bInterfaceNumber"), &num)) {
            io_service_t parent = 0;
            if (IORegistryEntryGetParentEntry(intf, kIOServicePlane, &parent) == KERN_SUCCESS) {
                UVCDevice *d = open_device(parent, (uint8_t)num);
                if (d) out[count++] = d;
                IOObjectRelease(parent);
            }
        }
        IOObjectRelease(intf);
    }
    IOObjectRelease(it);
    return count;
}

void uvc_close(UVCDevice *d) {
    if (!d) return;
    DeviceRef dev = d->dev;
    if (dev) (*dev)->Release(dev);
    free(d);
}

const char *uvc_name(const UVCDevice *d) {
    return d->name;
}

// Control requests go over the default pipe, which works without opening (and so
// without stealing) the device from the system's own UVC driver.
static int request(UVCDevice *d, uint8_t direction, uint8_t unit, uint8_t selector, uint8_t bRequest,
                   void *buf, uint16_t len) {
    DeviceRef dev = d->dev;
    IOUSBDevRequestTO req = {
        .bmRequestType = USBmakebmRequestType(direction, kUSBClass, kUSBInterface),
        .bRequest = bRequest,
        .wValue = (uint16_t)(selector << 8),
        .wIndex = (uint16_t)(unit << 8 | d->vcInterface),
        .wLength = len,
        .pData = buf,
        .noDataTimeout = 300,
        .completionTimeout = 300,
    };
    return (*dev)->DeviceRequestTO(dev, &req);
}

int uvc_get(UVCDevice *d, uint8_t unit, uint8_t selector, uint8_t bRequest, void *buf, uint16_t len) {
    return request(d, kUSBIn, unit, selector, bRequest, buf, len);
}

int uvc_set(UVCDevice *d, uint8_t unit, uint8_t selector, const void *buf, uint16_t len) {
    return request(d, kUSBOut, unit, selector, UVC_SET_CUR, (void *)buf, len);
}
