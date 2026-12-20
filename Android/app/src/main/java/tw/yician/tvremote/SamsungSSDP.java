package tw.yician.tvremote;

import java.net.DatagramPacket;
import java.nio.charset.StandardCharsets;
import java.util.regex.Pattern;

/** Some Tizen displays advertise DIAL but never answer MediaRenderer. */
final class SamsungSSDP {
  private static final String MEDIA = "urn:schemas-upnp-org:device:MediaRenderer:1";
  private static final String DIAL = "urn:dial-multiscreen-org:service:dial:1";

  private static final Pattern SAMSUNG = Pattern.compile("(?i)\\bsamsung\\b|\\bsamsung_upnp_sdk/");

  static byte[][] queries() {
    return new byte[][] {query(MEDIA), query(DIAL)};
  }

  private static byte[] query(String service) {
    return ("M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\n"
            + "MAN: \"ssdp:discover\"\r\nMX: 2\r\nST: " + service + "\r\n\r\n")
        .getBytes(StandardCharsets.US_ASCII);
  }

  static boolean matches(DatagramPacket packet) {
    if (packet.getLength() >= 4096) return false;
    String[] lines =
        new String(packet.getData(), packet.getOffset(), packet.getLength(), StandardCharsets.US_ASCII)
            .split("\r\n", -1);
    if (!lines[0].equalsIgnoreCase("HTTP/1.1 200 OK")) return false;
    boolean samsung = false, service = false;
    for (int i = 1; i < lines.length && !lines[i].isEmpty(); i++) {
      int colon = lines[i].indexOf(':');
      if (colon < 0) continue;
      String key = lines[i].substring(0, colon);
      String value = lines[i].substring(colon + 1).trim();
      if ("server".equalsIgnoreCase(key)) {
        samsung = SAMSUNG.matcher(value).find();
      } else if ("st".equalsIgnoreCase(key)) {
        service = MEDIA.equalsIgnoreCase(value) || DIAL.equalsIgnoreCase(value);
      }
    }
    return samsung && service;
  }
}
