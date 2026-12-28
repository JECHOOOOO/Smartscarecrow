"""BlueZ GATT bridge to the existing hotspot-only manager."""
import json
import os
import subprocess
import threading
import time
from pathlib import Path
import dbus
import dbus.service as svc
from gi.repository import GLib
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

UUID = 'b722a980-b1d7-49fe-93b7-beb667298af1'
CHAR = UUID.replace('980-', '981-')
ROOT = '/scwifi'
SERVICE = ROOT + '/service0'
VALUE = SERVICE + '/char0'
PROP = 'org.freedesktop.DBus.Properties'
ADV = 'org.bluez.LEAdvertisement1'
manager = 'org.freedesktop.DBus.ObjectManager'
key = AESGCM(Path('/etc/scarecrow-ap/ble.key').read_bytes())
sessions = {}
lock = threading.Lock()
state = Path('/var/lib/sc-ble-wifi')


def authenticate(session, packet):
    mode = session['mode']
    token = state / 'invite'
    if mode == b'I':
        if time.time() - token.stat().st_mtime > 3600:
            raise ValueError
        cipher = AESGCM(token.read_bytes())
    elif mode == b'K':
        cipher = AESGCM((state / session['id']).read_bytes())
    else:
        cipher = key
    obj = json.loads(cipher.decrypt(packet[:12], packet[12:], session['challenge']))
    if mode == b'I':
        if obj.get('action') != 'enroll':
            raise ValueError
        ident = bytes.fromhex(obj['id'])
        secret = bytes.fromhex(obj['secret'])
        if len(ident) != 16 or len(secret) != 32:
            raise ValueError
        dest = state / ident.hex()
        with dest.open('xb') as f:
            f.write(secret)
        try:
            token.unlink()
        except Exception:
            dest.unlink()
            raise
        cipher = AESGCM(secret)
        obj = {'action':'status','args':{}}
    session['cipher'] = cipher
    return obj


def process(device, session, obj):
    try:
        action = obj['action']
        args = obj['args']
        if action not in ('scan', 'status', 'join', 'disconnect', 'toggle') or not isinstance(args, dict):
            raise ValueError
        if action == 'toggle' and args.get('enabled') is not True:
            raise ValueError
        url = 'http://10.42.27.1:8787'
        result = subprocess.run(['/usr/bin/curl','-s','--interface','sc-ap','--max-time','19',
            '-H','Origin: '+url,'-H','Content-Type: application/json','--data-binary','@-',url+'/'+action],
            input=json.dumps(args, ensure_ascii=False).encode(), capture_output=True, timeout=21)
        data = json.loads(result.stdout)
        if action == 'status' and data.get('busy'):
            data = {'busy': True, 'message': data.get('message','')}
        if 'networks' in data:
            data['networks'] = [n for n in data['networks'] if n.get('available') or n['name']==data['name']]
            data['networks'] = data['networks'][:80]
            data['hotspot'] = 'ssid SmartScarecrow' in subprocess.check_output(
                ['/usr/sbin/iw','dev','sc-ap','info'], text=True)
    except Exception:
        data = {'error':'Wi-Fi service unavailable. Scan again.'}
    finally:
        lock.release()
    iv = os.urandom(12)
    payload = iv + session['cipher'].encrypt(iv, json.dumps(data,ensure_ascii=False).encode(), session['challenge'])
    session['reply'] = len(payload).to_bytes(2,'big') + payload


class Tree(svc.Object):
    @svc.method(manager, out_signature='a{oa{sa{sv}}}')
    def GetManagedObjects(self):
        return {s.path:{s.interface:s.props} for s in nodes}


class Node(svc.Object):
    def __init__(self, path, interface, **props):
        super().__init__(bus, path)
        self.path, self.interface, self.props = path, interface, props

    @svc.method(PROP, in_signature='s', out_signature='a{sv}')
    def GetAll(self, interface):
        return self.props if interface == self.interface else {}


class Advertising(Node):
    @svc.method(ADV)
    def Release(self):
        loop.quit()


class Characteristic(Node):
    @svc.method('org.bluez.GattCharacteristic1', in_signature='a{sv}',out_signature='ay')
    def ReadValue(self, options):
        s = sessions.get(str(options['device']), {})
        raw = s.get('challenge',b'')
        if s.get('used'):
            start = s['page']*480
            raw = s.get('reply',b'\0\0')[start:start+480]
        return dbus.ByteArray(raw[int(options.get('offset',0)):])

    @svc.method('org.bluez.GattCharacteristic1',in_signature='aya{sv}')
    def WriteValue(self, value, options):
        device = str(options['device'])
        buf = bytes(value)
        if buf in (b'H', b'I') or (len(buf)==17 and buf[:1]==b'K'):
            sessions[device] = dict(challenge=os.urandom(16), body=b'', page=0,
                                    mode=buf[:1], id=buf[1:].hex())
            return
        s = sessions.get(device)
        if not s:
            raise dbus.exceptions.DBusException('Reset required', name='org.bluez.Error.Failed')
        if len(buf)==2 and buf[:1]==b'P':
            s['page'] = buf[1]
            return
        if s.get('used') or buf[:1] not in (b'D',b'E') or len(s['body'])+len(buf)>1025:
            raise dbus.exceptions.DBusException('Invalid frame', name='org.bluez.Error.Failed')
        s['body'] += buf[1:]
        if buf[:1] == b'E':
            s['used'] = True
            packet = s.pop('body')
            if not lock.acquire(False):
                raise dbus.exceptions.DBusException('Busy', name='org.bluez.Error.InProgress')
            try:
                obj = authenticate(s, packet)
            except Exception:
                lock.release()
                raise dbus.exceptions.DBusException('Invalid key', name='org.bluez.Error.NotAuthorized') from None
            threading.Thread(target=process,args=(device,s,obj),daemon=True).start()


if __name__ == '__main__':
    from dbus.mainloop.glib import DBusGMainLoop
    DBusGMainLoop(set_as_default=True)
    bus = dbus.SystemBus()
    loop = GLib.MainLoop()
    adapter = bus.get_object('org.bluez','/org/bluez/hci0')
    dbus.Interface(adapter,PROP).Set('org.bluez.Adapter1','Powered',dbus.Boolean(True))
    nodes = [Node(SERVICE,'org.bluez.GattService1', UUID=UUID, Primary=dbus.Boolean(True)),
             Characteristic(VALUE,'org.bluez.GattCharacteristic1', UUID=CHAR,
                Service=dbus.ObjectPath(SERVICE), Flags=dbus.Array(['read','write'],signature='s'))]
    root = Tree(bus,ROOT)
    ad = Advertising('/scad',ADV,Type='peripheral',ServiceUUIDs=dbus.Array([UUID],signature='s'),
                     LocalName='SmartScarecrow', Discoverable=dbus.Boolean(True))
    def fail(err):
        print('Registration failed',err,flush=True)
        loop.quit()
    def advertise():
        dbus.Interface(adapter,'org.bluez.LEAdvertisingManager1').RegisterAdvertisement(
            '/scad',{},reply_handler=lambda:print('Ready',flush=True),error_handler=fail)
    bus.add_signal_receiver(lambda path,interfaces:sessions.pop(str(path),None) if 'org.bluez.Device1' in interfaces else None,
                            signal_name='InterfacesRemoved',dbus_interface=manager,bus_name='org.bluez')
    bus.watch_name_owner('org.bluez',lambda owner:None if owner else loop.quit())
    dbus.Interface(adapter,'org.bluez.GattManager1').RegisterApplication(
        ROOT,{},reply_handler=advertise,error_handler=fail)
    loop.run()
