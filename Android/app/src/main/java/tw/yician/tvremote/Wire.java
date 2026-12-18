package tw.yician.tvremote;

import static java.nio.charset.StandardCharsets.UTF_8;

import java.io.*;
import java.math.BigInteger;
import java.security.MessageDigest;
import java.security.interfaces.RSAPublicKey;
import java.util.*;

/** Only the protobuf fields used by Android TV Remote Service v2. */
final class Wire {
  static final int LIMIT = 1 << 20;
  // Chromecast accepts smaller packets but may never recognize their audio.
  static final int VOICE_BYTES = 20480;

  static boolean fixedVolume(Msg v) {
    return v.get(4) == 1 && !v.numbers.containsKey(6) && !v.numbers.containsKey(7)
        && !v.numbers.containsKey(8);
  }

  static int voiceAck(Msg message) throws IOException {
    if (!message.has(31)) return -1;
    Msg payload = message.child(31);
    return payload.has(2) && payload.fields.get(2).length != 0 ? -1 : payload.get(1);
  }

  static byte[] cat(byte[]... parts) {
    ByteArrayOutputStream b = new ByteArrayOutputStream();
    for (byte[] p : parts) b.write(p, 0, p.length);
    return b.toByteArray();
  }

  static byte[] var(int v) {
    ByteArrayOutputStream b = new ByteArrayOutputStream();
    while ((v & ~127) != 0) {
      b.write((v & 127) | 128);
      v >>>= 7;
    }
    b.write(v);
    return b.toByteArray();
  }

  static byte[] num(int field, int v) {
    return cat(var(field << 3), var(v));
  }

  static byte[] bytes(int field, byte[] v) {
    return cat(var((field << 3) | 2), var(v.length), v);
  }

  static byte[] text(int field, String v) {
    return bytes(field, v.getBytes(UTF_8));
  }

  static byte[] pair(int field, byte[] body) {
    return cat(num(1, 2), num(2, 200), bytes(field, body));
  }

  static byte[] key(int code) {
    return bytes(10, cat(num(1, code), num(2, 3)));
  }

  // A fresh focus supersedes both batch counters. A supplied zero is still authoritative.
  static final class Keyboard {
    private Integer focusedIme, focusedField;
    private int batchIme, batchField;

    synchronized void receive(Msg m) throws IOException {
      if (m.has(20)) {
        Msg focus = m.child(20);
        focusedIme = counter(focus.child(1));
        focusedField = counter(focus.child(2));
        batchIme = batchField = 0;
      }
      if (m.has(22) && m.child(22).has(2)) focusedField = m.child(22).child(2).get(1);
      if (m.has(21)) {
        Msg batch = m.child(21);
        batchIme = batch.get(1);
        batchField = batch.get(2);
      }
    }

    private static Integer counter(Msg msg) {
      return msg.numbers.containsKey(1) ? msg.get(1) : null;
    }

    synchronized byte[] text(String input) {
      return edit(focusedIme == null ? batchIme : focusedIme,
          focusedField == null ? batchField : focusedField, input);
    }
  }

  static byte[] edit(int ime, int target, String input) {
    byte[] content = cat(num(1, input.length()), num(2, input.length()), text(3, input));
    return bytes(21, cat(num(1, ime), num(2, target), bytes(3, cat(num(1, 1), bytes(2, content)))));
  }

  private static long read(InputStream in) throws IOException {
    long n = 0;
    for (int shift = 0; shift < 64; shift += 7) {
      int b = in.read();
      if (b < 0) throw new EOFException();
      if (shift == 63 && b > 1) throw new IOException("varint");
      n |= (long) (b & 127) << shift;
      if (b < 128) return n;
    }
    throw new IOException("varint");
  }

  static Msg frame(DataInputStream in) throws IOException {
    long size = read(in);
    if (size < 1 || size > LIMIT) throw new IOException("size");
    byte[] frame = new byte[(int) size];
    in.readFully(frame);
    return new Msg(frame);
  }

  static final class Msg {
    final Map<Integer, Long> numbers = new HashMap<>();
    final Map<Integer, byte[]> fields = new HashMap<>();

    Msg(byte[] bytes) throws IOException {
      DataInputStream in = new DataInputStream(new ByteArrayInputStream(bytes));
      while (in.available() > 0) {
        long tag = read(in);
        if (tag < 8 || tag > 0xffffffffL) throw new IOException("tag");
        int field = (int) (tag >>> 3);
        switch ((int) tag & 7) {
          case 0:
            numbers.put(field, read(in));
            break;
          case 1:
            in.readLong();
            break;
          case 2:
            long size = read(in);
            if (size < 0 || size > in.available()) throw new IOException("field");
            byte[] v = new byte[(int) size];
            in.readFully(v);
            fields.put(field, v);
            break;
          case 5:
            in.readInt();
            break;
          default:
            throw new IOException("type");
        }
      }
    }

    int get(int i) {
      return numbers.getOrDefault(i, 0L).intValue();
    }

    boolean has(int i) {
      return fields.containsKey(i);
    }

    Msg child(int i) throws IOException {
      return new Msg(fields.getOrDefault(i, new byte[0]));
    }

    String string(int i) {
      return new String(fields.getOrDefault(i, new byte[0]), UTF_8);
    }
  }

  static byte[] unsigned(BigInteger v) {
    byte[] b = v.toByteArray();
    return b[0] == 0 ? Arrays.copyOfRange(b, 1, b.length) : b;
  }

  static byte[] proof(RSAPublicKey local, RSAPublicKey tv, String code) throws Exception {
    if (!code.matches("[A-Fa-f0-9]{6}")) return null;
    int value = Integer.parseInt(code, 16);
    byte[] hash =
        MessageDigest.getInstance("SHA-256")
            .digest(
                cat(
                    unsigned(local.getModulus()),
                    unsigned(local.getPublicExponent()),
                    unsigned(tv.getModulus()),
                    unsigned(tv.getPublicExponent()),
                    new byte[] {(byte) (value >> 8), (byte) value}));
    return (hash[0] & 255) == (value >> 16) ? pair(40, bytes(1, hash)) : null;
  }
}
