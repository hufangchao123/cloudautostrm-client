#import <Foundation/Foundation.h>
#import <Capacitor/Capacitor.h>

CAP_PLUGIN(NativePlayerPlugin, "NativePlayer",
           CAP_PLUGIN_METHOD(play, CAPPluginReturnPromise);
)
