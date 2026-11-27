# Reads the self-test report that fm1_bist*_top sends over the board UART (115200 8N1) and prints the last line:
#   N=<mismatches> a=<sample index> b=<chip output> c=<model value> d e f g h i (the 2nd and 3rd mismatch)
# usage: python3 read_bist.py [seconds]    (the UART often stays silent after the 2nd load following a USB replug)
import os, glob, termios, time, select, re, sys
port = glob.glob('/dev/serial/by-id/usb-SIPEED_USB_Debugger_*-if01-port0')[0]
fd = os.open(port, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
a = termios.tcgetattr(fd); a[0]=a[1]=a[3]=0; a[2]=termios.CS8|termios.CREAD|termios.CLOCAL
a[4]=a[5]=termios.B115200; termios.tcsetattr(fd, termios.TCSANOW, a)
buf=b''; end=time.time()+float(sys.argv[1] if len(sys.argv)>1 else 3)
while time.time()<end:
    if select.select([fd],[],[],0.05)[0]: buf+=os.read(fd,256)
ls=[l.strip() for l in buf.decode('latin1').split('\n') if re.match(r'^N=[0-9a-f]{4} a=[0-9a-f]{4} b=[0-9a-f]{4} c=[0-9a-f]{4} d=[0-9a-f]{4} e=[0-9a-f]{4} f=[0-9a-f]{4} g=[0-9a-f]{4} h=[0-9a-f]{4} i=[0-9a-f]{4}$',l.strip())]
print(ls[-1] if ls else "no result line; tail=%r"%buf[-60:])
