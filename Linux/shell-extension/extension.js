// Locks the session with the password prompt up at once.
//
// GNOME's own Lock() slides the lock screen in, fades it to black and announces the screen
// saver as active, at which gnome-settings-daemon turns the monitor off. That suits walking
// away; here somebody has just come back. So this locks without the animation and holds
// the announcement back until nobody has touched the computer for a while.
//
// "unlock-dialog" is among the session modes for that wait: it happens on the lock screen.
import Gio from 'gi://Gio';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';

const PATH = '/io/github/cbandeira/AsciiDeepSpace';
const IFACE = `<node><interface name="io.github.cbandeira.AsciiDeepSpace">
  <method name="Lock"><arg type="b" direction="out" name="locked"/></method>
</interface></node>`;
/// idle time on the password prompt before GNOME may turn the monitor off, in ms
const BLANK_AFTER = 30000;
const FADE_TIME = 300;

export default class AsciiDeepSpaceLock extends Extension {
    enable() {
        this._idle = global.backend.get_core_idle_monitor();
        this._watch = 0;
        this._dbus = Gio.DBusExportedObject.wrapJSObject(IFACE, this);
        this._dbus.export(Gio.DBus.session, PATH);
    }

    disable() {
        this._dropWatch();
        this._dbus.unexport();
        this._dbus = null;
        this._idle = null;
    }

    /// D-Bus method. True once the session is locked.
    Lock() {
        const shield = Main.screenShield;
        if (!shield)
            return false;
        if (shield.locked)
            return true;
        // Own properties shadow the class methods for this one call.
        shield._resetLockScreen = () => {
            delete shield._resetLockScreen;
            shield._resetLockScreen({animateLockScreen: false, fadeToBlack: false});
        };
        shield._setActive = () => {};
        try {
            shield.lock(false);
        } finally {
            delete shield._resetLockScreen;
            delete shield._setActive;
        }
        if (!shield.locked)
            return false;
        shield._dialog?.activate();
        this._dropWatch();
        this._watch = this._idle.add_idle_watch(BLANK_AFTER, () => this._letBlank());
        return true;
    }

    /// Back to GNOME's normal course: fade out, then the monitor may go off.
    _letBlank() {
        this._dropWatch();
        const shield = Main.screenShield;
        if (shield?.locked && !shield.active)
            shield._activateFade(shield._shortLightbox, FADE_TIME);
    }

    _dropWatch() {
        if (this._watch)
            this._idle.remove_watch(this._watch);
        this._watch = 0;
    }
}
