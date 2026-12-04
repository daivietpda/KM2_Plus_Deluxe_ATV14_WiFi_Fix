package org.openfirmware.km2.atv14.unlock;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.net.Uri;
import android.os.Binder;
import android.os.Bundle;

import java.lang.reflect.Method;

/** Narrow helper: only reads status or writes the two fixed unlock values. */
public final class SystemControlProvider extends ContentProvider {
    private static final String IFACE =
            "vendor.amlogic.hardware.systemcontrol@1.0::ISystemControl";
    private static final String SERVICE = "default";
    private static final String CONFIRM = "KM2-PLUS-DELUXE-ATV14-UNLOCK";
    private static final String KEY_FACTORY_FLAG = "factory_flag";
    private static final String KEY_USID = "usid";
    private static final String KEY_LOCK = "ubootenv.var.lock";
    private static final String KEY_BOOTCMD = "ubootenv.var.bootcmd";
    private static final int TX_WRITE_UNIFY_KEY = 26;
    private static final int TX_READ_UNIFY_KEY = 27;
    private static final int TX_GET_BOOT_ENV = 31;
    private static final int TX_SET_BOOT_ENV = 32;

    @Override public boolean onCreate() { return true; }

    @Override
    public Bundle call(String method, String arg, Bundle extras) {
        enforceShellOrRoot();
        Bundle out = new Bundle();
        try {
            if ("probe".equals(method)) {
                Snapshot current = snapshot();
                putSnapshot(out, "", current);
                out.putBoolean("ok", current.readable());
                if (!current.readable()) {
                    out.putString("error", "one or more required values could not be read");
                }
                return out;
            }
            if (!"prepare".equals(method)) {
                throw new SecurityException("unsupported method");
            }
            String suppliedConfirm = extras == null ? null : extras.getString("confirm");
            if (!CONFIRM.equals(suppliedConfirm)) {
                throw new SecurityException("confirmation rejected");
            }
            String expectedSerial = arg == null ? "" : arg.trim();
            if (!expectedSerial.matches("[A-Za-z0-9._-]{6,64}")) {
                throw new SecurityException("invalid expected serial");
            }

            Snapshot before = snapshot();
            putSnapshot(out, "pre_", before);
            requireStatus(before.usid, "usid");
            requireStatus(before.factoryFlag, "factory_flag");
            requireStatus(before.lock, "lock");
            if (!expectedSerial.equals(before.usid.value)) {
                throw new IllegalStateException("serial mismatch");
            }
            if (!("factory_flag".equals(before.factoryFlag.value)
                    || "unlock".equals(before.factoryFlag.value))) {
                throw new IllegalStateException("unexpected factory_flag");
            }
            if (!("10101000".equals(before.lock.value)
                    || "10100000".equals(before.lock.value))) {
                if ("10000000".equals(before.lock.value)) {
                    throw new IllegalStateException(
                            "OEM Unlock is disabled; enable it in Developer options first");
                }
                throw new IllegalStateException("unexpected lock value");
            }

            boolean wroteFactoryFlag = false;
            boolean wroteLock = false;
            if (!"unlock".equals(before.factoryFlag.value)) {
                int status = writeUnifyKey(KEY_FACTORY_FLAG, "unlock");
                out.putInt("factory_write_status", status);
                if (status != 0) {
                    throw new IllegalStateException("factory_flag write failed, status=" + status);
                }
                wroteFactoryFlag = true;
            }
            if (!"10100000".equals(before.lock.value)) {
                writeBootEnv(KEY_LOCK, "10100000");
                wroteLock = true;
            }

            Snapshot after = snapshot();
            putSnapshot(out, "post_", after);
            out.putBoolean("wrote_factory_flag", wroteFactoryFlag);
            out.putBoolean("wrote_lock", wroteLock);
            boolean ok = after.readable()
                    && expectedSerial.equals(after.usid.value)
                    && "unlock".equals(after.factoryFlag.value)
                    && "10100000".equals(after.lock.value);
            out.putBoolean("ok", ok);
            if (!ok) out.putString("error", "post-write verification failed");
        } catch (Throwable error) {
            out.putBoolean("ok", false);
            out.putString("error", error.getClass().getName() + ": "
                    + String.valueOf(error.getMessage()));
        }
        return out;
    }

    private static void enforceShellOrRoot() {
        int uid = Binder.getCallingUid();
        if (uid != 0 && uid != 2000) {
            throw new SecurityException("caller must be shell or root; uid=" + uid);
        }
    }

    private static Snapshot snapshot() throws Exception {
        return new Snapshot(
                readString(TX_READ_UNIFY_KEY, KEY_FACTORY_FLAG),
                readString(TX_READ_UNIFY_KEY, KEY_USID),
                readString(TX_GET_BOOT_ENV, KEY_LOCK),
                readString(TX_GET_BOOT_ENV, KEY_BOOTCMD));
    }

    private static void requireStatus(ReadResult result, String label) {
        if (result.status != 0) {
            throw new IllegalStateException(label + " read failed, status=" + result.status);
        }
    }

    private static void putSnapshot(Bundle out, String prefix, Snapshot snapshot) {
        out.putInt(prefix + "factory_status", snapshot.factoryFlag.status);
        out.putString(prefix + "factory_flag", snapshot.factoryFlag.value);
        out.putInt(prefix + "usid_status", snapshot.usid.status);
        out.putString(prefix + "usid", snapshot.usid.value);
        out.putInt(prefix + "lock_status", snapshot.lock.status);
        out.putString(prefix + "lock", snapshot.lock.value);
        out.putInt(prefix + "bootcmd_status", snapshot.bootcmd.status);
        out.putString(prefix + "bootcmd", snapshot.bootcmd.value);
    }

    private static Object[] transactionObjects() throws Exception {
        Class<?> hwBinder = Class.forName("android.os.HwBinder");
        Class<?> hwParcel = Class.forName("android.os.HwParcel");
        Object service = hwBinder.getMethod("getService", String.class, String.class)
                .invoke(null, IFACE, SERVICE);
        if (service == null) throw new IllegalStateException("SystemControl HAL unavailable");
        return new Object[] {
                service,
                hwParcel.getConstructor().newInstance(),
                hwParcel.getConstructor().newInstance(),
                hwParcel
        };
    }

    private static void transact(Object[] objects, int code) throws Exception {
        Class<?> hwParcel = (Class<?>) objects[3];
        Class<?> iHwBinder = Class.forName("android.os.IHwBinder");
        Method transact = iHwBinder.getMethod(
                "transact", int.class, hwParcel, hwParcel, int.class);
        transact.invoke(objects[0], code, objects[1], objects[2], 0);
        hwParcel.getMethod("verifySuccess").invoke(objects[2]);
        hwParcel.getMethod("releaseTemporaryStorage").invoke(objects[1]);
    }

    private static void writeString(Object parcel, Class<?> parcelClass, String value)
            throws Exception {
        parcelClass.getMethod("writeString", String.class).invoke(parcel, value);
    }

    private static ReadResult readString(int transaction, String key) throws Exception {
        Object[] objects = transactionObjects();
        Class<?> hwParcel = (Class<?>) objects[3];
        try {
            hwParcel.getMethod("writeInterfaceToken", String.class).invoke(objects[1], IFACE);
            writeString(objects[1], hwParcel, key);
            transact(objects, transaction);
            int status = (Integer) hwParcel.getMethod("readInt32").invoke(objects[2]);
            String value = (String) hwParcel.getMethod("readString").invoke(objects[2]);
            return new ReadResult(status, value);
        } finally {
            release(objects[2]);
        }
    }

    private static int writeUnifyKey(String key, String value) throws Exception {
        Object[] objects = transactionObjects();
        Class<?> hwParcel = (Class<?>) objects[3];
        try {
            hwParcel.getMethod("writeInterfaceToken", String.class).invoke(objects[1], IFACE);
            writeString(objects[1], hwParcel, key);
            writeString(objects[1], hwParcel, value);
            transact(objects, TX_WRITE_UNIFY_KEY);
            return (Integer) hwParcel.getMethod("readInt32").invoke(objects[2]);
        } finally {
            release(objects[2]);
        }
    }

    private static void writeBootEnv(String key, String value) throws Exception {
        Object[] objects = transactionObjects();
        Class<?> hwParcel = (Class<?>) objects[3];
        try {
            hwParcel.getMethod("writeInterfaceToken", String.class).invoke(objects[1], IFACE);
            writeString(objects[1], hwParcel, key);
            writeString(objects[1], hwParcel, value);
            transact(objects, TX_SET_BOOT_ENV);
        } finally {
            release(objects[2]);
        }
    }

    private static void release(Object parcel) {
        try { parcel.getClass().getMethod("release").invoke(parcel); }
        catch (Throwable ignored) { }
    }

    private static final class ReadResult {
        final int status;
        final String value;
        ReadResult(int status, String value) {
            this.status = status;
            this.value = value == null ? "" : value;
        }
    }

    private static final class Snapshot {
        final ReadResult factoryFlag;
        final ReadResult usid;
        final ReadResult lock;
        final ReadResult bootcmd;
        Snapshot(ReadResult factoryFlag, ReadResult usid, ReadResult lock, ReadResult bootcmd) {
            this.factoryFlag = factoryFlag;
            this.usid = usid;
            this.lock = lock;
            this.bootcmd = bootcmd;
        }
        boolean readable() {
            return factoryFlag.status == 0 && usid.status == 0
                    && lock.status == 0 && bootcmd.status == 0;
        }
    }

    @Override public String getType(Uri uri) { return null; }
    @Override public Cursor query(Uri uri, String[] projection, String selection,
            String[] selectionArgs, String sortOrder) { return null; }
    @Override public Uri insert(Uri uri, ContentValues values) { return null; }
    @Override public int delete(Uri uri, String selection, String[] selectionArgs) { return 0; }
    @Override public int update(Uri uri, ContentValues values, String selection,
            String[] selectionArgs) { return 0; }
}
