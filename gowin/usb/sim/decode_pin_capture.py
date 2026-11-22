"""Decode frozen 48MHz DP/DN samples; strict four-sample bit cells.

Physical failures retain the raw samples for inspection; do not silently round
malformed/ambiguous bit widths into valid packets. This is digital pin sampling,
not an analog measurement at the downstream stick.
"""
from pathlib import Path
import json,sys
from test_wire_decode import decode_packet

def decode_words(words):
    assert len(words)==1024
    levels=[(word>>(2*j))&3 for word in words for j in range(8)]
    result=[];cursor=0
    while cursor<len(levels):
        try:start=levels.index(1,cursor)
        except ValueError:break
        try:end=levels.index(0,start)
        except ValueError:break  # final packet can be truncated by capture limit
        if end+8>=len(levels):break
        rows=[(i,levels[i],0,1) for i in range(start,end+9)]
        item={'start_sample':start,'eop_sample':end}
        try:item['bytes']=decode_packet(rows).hex()
        except AssertionError as e:item['decode_error']=str(e)
        result.append(item);cursor=end+9
    return result

if __name__=='__main__':
    text=Path(sys.argv[1]).read_text().replace('\\r\\n','\n')
    if 'Pin samples:' in text:
        text=text.split('LSB first',1)[1].split('Dropped;',1)[0]
    words=[int(w,16) for w in text.split()]
    print(json.dumps(decode_words(words),indent=2))
