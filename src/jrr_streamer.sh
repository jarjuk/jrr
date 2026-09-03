#!/bin/bash

# ------------------------------------------------------------------
# traps

# set -eou pipefail
set -eE

trap 'err_report $? $LINENO' ERR 
# trap 'err_report $? $LINENO' EXIT
trap terminator TERM

err_report() {
    if [ $1 != 0 ]; then
        echo "$0, exiting error $1 from line $2"
        log 1 "$0, exiting error $1 from line $2"
        exit $1
    else 
        echo "$0, exiting normally from line $2"
    fi
    exit $1
}

terminator() {
    pkill -TERM -P $!
    log 1 "Terminated"
    exit 0
}


# ------------------------------------------------------------------
# Default configs

VERSION=0.1
# 1=warning
DEBUG=1
TS_FORMAT="+%Y%m%d_%H%M%S"

# output device, one from list-devices, default  none
AUDIO_OUT="" 
SOUND_DIR=$HOME/tmp

DURATION=60
LEFT_FREQ="1000"
RIGHT_FREQ="440"
VOLUME=1.0
# override
FILE=""

# filter_complex string to add for stero/mono
MONO_OR_STEREO_CMD=""

# Left and Right channel gains
RGAIN=1.0
LGAIN=1.0
GAIN=0.75
# GAIN=5.0

# Firmware update configs
LOCAL_REPO=$HOME/jrr/
PENDING_LINK=$LOCAL_REPO/src.next

# parameter for amixer -c ALSA_CARD (empty locate automagically)
ALSA_CARD=""

# default volume on ALSA_CARD
ALSA_VOLUME="95%"

# Recording
RTP_VIA_SDP=/tmp/jrr-rtp.sdp
RTP_PORT=1234
REC_FILE="$HOME/share/rec/jrr-$(date $TS_FORMAT).wav"
# REC_FILE="$HOME/share/rec/jrr-recording.wav"

# ------------------------------------------------------------------
# Subrus

log() {
    local LEVEL=$1
    local MSG=$2
    if [ $DEBUG -ge $LEVEL ]; then
        	echo "$(date $TS_FORMAT): $0 |$MSG" 1>&2
    fi
}

error_msg() {
    local MSG=$1
    logger "$MSG"
    log 1 "$MSG"
}

usage() {
    echo 
    echo usage: $(basename $0)
    echo $0 - $VERSION
    echo ""
    echo "Generate sine waves"
    echo ""
    echo "Usage:"
    echo "$0 [options]  -- <commands>"
    echo "options:"
    echo "--sh_trace"
    echo "--version             : print out version number && exit 0"
    echo "--mono                : pan stereo streams to one mono stream"
    echo "--filter FILTER       : manyally set FILTER"
    echo "--stereo              : streo streams (default)"
    echo "--device AUDIO_OUT    : Set audio AUDIO_OUT one from 'list-devices', defaults $AUDIO_OUT"
    echo "--gain GAIN           : Volume gain, default $GAIN"
    echo "--rgain RGAIN         : Volume on right channel, default $RGAIN"
    echo "--lgain LGAIN         : Volume on left channel, default $LGAIN"
    echo "--start-freq FREQ     : Set START_FREQ"
    echo "--end-freq FREQ       : Set END_FREQ"
    echo "--left FREQ           : Set left ch frequency, default $LEFT_FREQ"
    echo "--left FREQ           : Set left ch frequency, default $LEFT_FREQ"
    echo "--right FREQ          : Set right ch frequency, default $RIGHT_FREQ"
    echo "--volume VOLUME       : Set output VOLUME"
    echo "--duration DURATION   : Set duration of generated sound file to DURATION=$DURATION secs"
    echo "--file FILE           : Use sound FILE"
    echo "--debug|-v (multiple) : increment debug level"
    echo "-?|--help             : usage"
    echo ""
    echo "commands:"
    echo "alsa-devices          : list ALSA hw devices"
    echo "list-devices          : list audio devices"
    echo "gen                   : sine signal generator RIGHT=$RIGHT_FREQ Hz, LEFT=$LEFT_FREQ Hz, GAIN=$GAIN DURATION=$DURATION s"
    echo "sine                  : generate 'sine FILE'"
    echo "chirp-file            : generate 'chirp START_FREQ END_FREQ to FILE'"    
    echo "play FILE             : play FILE"
    echo "chirp                 : stream chirp START_FREQ END_FREQ  with GAIN to alsa $AUDIO_OUT"
    echo "stream URL            : stream URL with GAIN (action from jrr.py)"
    echo "record                : record RTP_VIA_SDP=$RTP_VIA_SDP on RTP_PORT=$RTP_PORT to REC_FILE=$REC_FILE"    
    echo "probe                 : probe RTP_VIA_SDP=$RTP_VIA_SDP"
    echo "dmsg MSG              : send MSG to kernel /dev/kmsg"
    echo "wifi-setup SSID PASSWD: configure wifi SSID and PASSWORD"
    echo "fw-download U         : Download firmware from url U to LOCAL_REPO=$LOCAL_REPO"
    echo "fw-unpack U           : Unpack firmware package in LOCAL_REPO downloaded from url U"
    echo "                        forexample U=https://github.com/jarjuk/jrr/archive/refs/tags/jrr-0.0.0.zip"
    echo "fw-pending U          : Set symbolic link to fw unpacked into LOCAL_REPO fo remote repo url U"
    echo "firmware U            : Download, unpack and mark pending in LOCAL_REPO remote repo firmware url U"        
    echo ""
    echo "Examples:"
    echo ""
    echo
    echo "# generate sine wave LEFT_FREQ=$LEFT_FREQ, RIGHT_FREQ=$RIGHT_FREQ to sound FILE=$FILE w"
    echo "$0 sine"
    echo ""
    echo "# play sound FILE=$FILE"
    echo "$0 play"
    echo ""
    echo "# stream URL"
    echo "$0 stream https://jarviradio.radiotaajuus.fi:9000/jr"
    echo ""

}

init_audio_out() {
    # Try USB ADC card
    log 2 "Init audio starts"
    log 3 "Audio devices $(aplay -L | grep '^hw:')"
    AUDIO_OUT=$(aplay -L | grep '^hw:CARD=Audio') || : 
    log 3 "Found AUDIO_OUT=$AUDIO_OUT"    
    if [ -z "$AUDIO_OUT" ]; then
        log 3 "Trying aplay -L | grep '^hw:CARD=SE' for AUDIO_OUT"    
        AUDIO_OUT=$(aplay -L | grep '^hw:CARD=SE') || : 
    fi
    if [ -z "$AUDIO_OUT" ]; then
        log 3 "Trying aplay -L | grep '^hw:CARD=DAC' for AUDIO_OUT"    
        AUDIO_OUT=$(aplay -L | grep '^hw:CARD=DAC') || : 
    fi
    if [ -z "$AUDIO_OUT" ]; then
        log 3 "Trying aplay -L | grep '^hw:CARD=Headphones' for AUDIO_OUT"    
        AUDIO_OUT=$(aplay -L | grep '^hw:CARD=Headphones') || : 
    fi
    if [ -z "$AUDIO_OUT" ]; then
        log 1 "Could not set AUDIO_OUT from $(aplay -L | grep '^hw:' || : ) devices"
    fi
    log 2 "init_audio_out: done AUDIO_OUT='$AUDIO_OUT'"

}

init_ALSA_CARD() {
    log 1 "init_ALSA_CARD: starting with ALSA_CARD='$ALSA_CARD'"
    if [ -z "$ALSA_CARD" ]; then
        log 3 "init_ALSA_CARD: try USB-Audio in /proc/asound/cards"    
        ALSA_CARD=$(awk -F'[][]' '/USB-Audio/ {print $2}' /proc/asound/cards)
    fi
    if [ -z "$ALSA_CARD" ]; then
        log 3 "init_ALSA_CARD: try USB in /proc/asound/cards"    
        ALSA_CARD=$(awk -F'[][]' '/USB/ {print $2}' /proc/asound/cards)
    fi
    log 1 "init_ALSA_CARD: done with ALSA_CARD='$ALSA_CARD'"
}

set_alsa_volume() {
    local card="$1"; shift
    local volume="$1"; shift
    log 1 "set_alsa_volume: card=$card, volume=$volume"
    amixer -c $card sset Headphone $volume
}

wget_o() {
    local source=$1
    local dest=$2

    if [ -d $dest ]; then
        dest=$dest/$(basename $source)
    fi
    log 2 "wget_o: dest=$dest, source=$source"
    wget -O $dest $source
}

unpack() {
    local url=$1; shift
    local ddir=$1; shift
    
    local packed_file=$ddir/$(basename $url)

    log 2 "unpack: url=$url, ddir=$ddir"
    log 2 "unpack: checking packed_file=$packed_file"

    if [ ! -f $packed_file ]; then
       error_msg "No file packed_file=$packed_file to unpack "
       exit 1
    fi

    log 2 "unpack: 'unzip $packed_file -d $packed_file'"
    if [ $DEBUG -ge 3 ]; then
        unzip -l $packed_file 
    fi
    # -o overwrite, -d destination directory
    unzip -o $packed_file -d $ddir

    # cleanup zipfile after unpack
    rm -f $packed_file
    
}

# - used tmp directory for release content (cleaned afterwards)
# - creates firware directory for src -directory
# - added bin sub-directory in this firware directory
# - point src.next to firware directory

pending() {
    local url=$1; shift
    local ddir=$1; shift
    log 2 "pending: url=$url, ddir=$ddir"

    local pkg_name=$(basename $url)
    local version="${pkg_name%.*}"
    log 2 "pending: pkg_name=$pkg_name, version=$version"    
    
    local un_packed_directory=$ddir/jrr-$version

    # Exepect to find unpackaged directrory
    if [ ! -d $un_packed_directory ]; then
        error_msg "No directory un_packed_directory=$un_packed_directory in: '$(ls -1 $ddir)'"
        exit 1
    fi



    local un_packed_directory_tmp=${un_packed_directory}.tmp
    local un_packed_directory_src=$un_packed_directory_tmp/src
    local un_packed_directory_bin=$un_packed_directory_tmp/bin    

    mv $un_packed_directory ${un_packed_directory}.tmp
    
    # Expect to see src -sub directory in 'un_packed_directory_tmp'
    if [ ! -d $un_packed_directory_src ]; then
        error_msg "No directory src directory under un_packed_directory=$un_packed_directory_tmp in: '$(ls -1 $un_packed_directory_tmp)'"
        exit 1
        
    fi

    # replace un_packed_directory with src -subdirecory
    mv ${un_packed_directory_src} ${un_packed_directory}
    # create bin -subdirectory under src -subdirecory
    mv ${un_packed_directory_bin} ${un_packed_directory}/bin    
    rm -rf $un_packed_directory_tmp

    # PENDING_LINK points to 'un_packed_directory' (with content of
    # src -subdirectory)
    rm -f $PENDING_LINK 
    ln -s $un_packed_directory $PENDING_LINK 
}


# Options - after functions


# ------------------------------------------------------------------
while :
do
    if [ -z "$1" ]; then
	    break
    fi

    log 3 "Check option for '$1'"

    case "$1" in
        
	--sh_trace|--sh-trace)
	    set -x
	    shift
	    ;;
    
	--volume)
	    shift
	    VOLUME=$1; shift
	    ;;

	--gain)
	    shift
	    GAIN=$1; shift
	    ;;
    
	--mono)
	    shift
	    MONO_OR_STEREO_CMD=",pan=mono|c0=0.5*c0+0.5*c1"
	    ;;
    
	--filter)
	    shift
	    FILTER_CMD="$1"; shift
        log 1 "FILTER_CMD=$FILTER_CMD"
	    ;;
    
	--stereo)
	    shift
	    MONO_OR_STEREO_CMD=""
	    ;;
    
	--rgain)
	    shift
	    RGAIN=$1; shift
	    ;;

	--lgain)
	    shift
	    LGAIN=$1; shift
	    ;;

	--device)
	    shift
	    AUDIO_OUT=$1; shift
        log 2 "Opiotion --device $AUDIO_OUT"
	    ;;

	--start-freq)
	    shift
	    START_FREQ=$(($1+0)); shift
	    ;;
    
	--end-freq)
	    shift
	    END_FREQ=$(($1+0)); shift
	    ;;
    
	--left)
	    shift
	    # LEFT_FREQ=$1; shift
	    LEFT_FREQ=$(($1+0)); shift
	    ;;
    
	--file)
	    shift
	    FILE=$1; shift
	    ;;
    
	--duration)
	    shift
	    DURATION=$1; shift
        log 1 "set DURATION=$DURATION"
	    ;;
    
	--right)
	    shift
	    # RIGHT_FREQ=$1; shift
	    RIGHT_FREQ=$(($1+0)); shift
	    ;;
    
	
	--debug|-v)
	    shift
	    DEBUG=`expr $DEBUG + 1`
	    log 1 "DEBUG=$DEBUG"
	    ;;


	-\?|--help)
	    usage
	    exit 2
	    ;;

	
	 '--')
	    break
	    ;;

	*)
	    break
	    ;;
    esac
done

if [ -z "$AUDIO_OUT" -o  "$AUDIO_OUT" = "-" ]; then
    log 2 "Call init audio"
    init_audio_out
fi    
log 2 "Using AUDIO_OUT=$AUDIO_OUT"


# ------------------------------------------------------------------
# actions

# Output usage - if no commands given
if [  $# -lt 1 ]; then
    usage
    exit 2
fi

DURATION_CMD=""
if [ $DURATION -gt 0 ]; then
   DURATION_CMD=":d=$DURATION"
fi
log 3 "DURATION_CMD=$DURATION_CMD"

while :
do

    log 3 "cmdline parameters left $#"
    if [  $# -lt 1 ]; then
	    break
    fi

    CMD=$1
    shift

    case "$CMD" in


        version) 
	        echo "$0 - $VERSION"
	        ;;

        true)
            ;;

        list-devices) 
            aplay -l
            echo "------------------------------------------------------------------"
            echo "Hardware devices"
            aplay -L | grep "^hw:"
            echo "------------------------------------------------------------------"
            echo "ffmpeg sinks"
            ffmpeg -sinks
	        ;;
        
        alsa-devices) 
            echo "------------------------------------------------------------------"
            echo "Alsa Hardware devices"
            aplay -L | grep "^hw:"
	        ;;

        # gen-stereo)
        #     echo "Running in host '$(hostname)' on $(date)"
        #     echo "LEFT_FREQ=$LEFT_FREQ, RIGHT_FREQ=$RIGHT_FREQ, FILE=$FILE"            
        #     echo "AUDIO_OUT=$AUDIO_OUT"
        #     echo "RGAIN=$RGAIN"
        #     echo "LGAIN=$LGAIN"
        #     echo "DURATION_CMD=$DURATION_CMD"
        #     echo "MONO_OR_STEREO_CMD=$MONO_OR_STEREO_CMD"
        #     (set -x; ffmpeg \
        #         -hide_banner -nostdin -y \
        #         -f lavfi -i "sine=frequency=$LEFT_FREQ$DURATION_CMD" \
        #         -f lavfi  -i "sine=frequency=$RIGHT_FREQ$DURATION_CMD" \
        #         -filter_complex "join=inputs=2[joined];[joined]aeval=$LGAIN*val(ch)|$RGAIN*val(ch)${MONO_OR_STEREO_CMD}[aout]" \
        #         -map "[aout]" \
        #         -ac 2 \
        #         -f alsa hw:CARD=Audio,DEV=0)
        #     ;;
        

        play)
            [[ -z "$FILE" ]] && (FILE="$1"; shift)
            log 1 "Playing '$(hostname)' on $(date) AUDIO_OUT=$AUDIO_OUT FILE=$FILE, GAIN=$GAIN, FILTER_CMD=$FILTER_CMD"
            # FILTER_CDM=MONO_OR_STEREO_CMD=", pan=mono|c0=0.5*c0+0.5*c1"
             (set -x;
                  ffmpeg \
                 -hide_banner -nostdin \
                 -i $FILE \
                 -filter_complex "[0:a]volume=volume=$GAIN ${FILTER_CMD}[aout]" \
                 -map "[aout]" -ac 2 \
                 -f alsa $AUDIO_OUT \
            ) >/dev/null  2>&1
             ;;

        chirp)
            [[ -z "$START_FREQ" ]] && START_FREQ=100 && echo "Using START_FREQ=$START_FREQ" 
            [[ -z "$END_FREQ" ]] && END_FREQ=2000 && echo "Using END_FREQ=$END_FREQ" 

            (set -x; 
             ffmpeg \
                 -hide_banner -nostdin -nostats -loglevel error \
                 -filter_complex "aevalsrc=sin(2*PI*($START_FREQ*t + ($END_FREQ-$START_FREQ)/(2*$DURATION)*t*t)):s=44100:d=$DURATION,aloop=loop=-1:size=$((44100*$DURATION)),pan=stereo|c0=c0|c1=c0,alimiter[aout]" \
                   -map "[aout]" -ac 2 \
                   -f alsa "$AUDIO_OUT" \
                 ) 2>&1
            ;;

        stream)
            # try to set ALSA_CARD if not set
            init_ALSA_CARD
            #  Set volume  on ALSA device
            set_alsa_volume "$ALSA_CARD" "$ALSA_VOLUME"
            echo "Running in host '$(hostname)' on $(date)"
            [[ -z "$FILE" ]] && (FILE="$1"; shift)
            URL=$FILE
            log 1 "AUDIO_OUT=$AUDIO_OUT, URL=$URL, GAIN=$GAIN rtp over RTP_PORT=$RTP_PORT via $RTP_VIA_SDP"
            # -filter_complex "[0:a]volume=volume=$GAIN ${MONO_OR_STEREO_CMD}[aout]" \
            (set -x;
                  ffmpeg \
                 -hide_banner -nostdin -nostats -loglevel error \
                 -i $URL \
                 -filter_complex "[0:a]volume=volume=$GAIN,pan=mono|c0=0.5*c0+0.5*c1,alimiter[aout]" \
                 -map "[aout]" -ac 2 \
                 -f alsa "$AUDIO_OUT" \
                 -map 0:a:0 -ar 48000 -ac 2 \
                 -c:a pcm_s16be \
                 -f rtp \
                 -sdp_file "$RTP_VIA_SDP" \
                 "rtp://127.0.0.1:$RTP_PORT"
            ) 2>&1
            ;;



        record)

            # Ensure 'rtpmap' in SDP-file instructing recorder how to decode rtp stream
            if ! grep -q 'rtpmap' "$RTP_VIA_SDP"; then
                log 1 "Modify RTP_VIA_SDP=$RTP_VIA_SDP: add rtpmap directive"
                echo "a=rtpmap:97 L16/48000/2" >> "$RTP_VIA_SDP"
            fi

            # Ensure that recording directory exist
            if [[ ! -d $(dirname $REC_FILE) ]]; then
                log 1 "Create directory $(dirname) $REC_FILE"
                mkdir -p "$(dirname $REC_FILE)"
            fi
     
            
            log 1 "record audio stream RTP_VIA_SDP=$RTP_VIA_SDP to REC_FILE=$REC_FILE"
            ffmpeg \
                -hide_banner -nostdin -loglevel error \
                -protocol_whitelist "file,udp,rtp" \
                -y \
                -i "$RTP_VIA_SDP" \
                -c:a pcm_s16le \
                -ar 48000 \
                -ac 2 \
                "$REC_FILE"
            ;;


        probe)

            ffprobe \
                -hide_banner \
                -protocol_whitelist "file,udp,rtp" \
                -i "$RTP_VIA_SDP"
            ;;

	    
        fplay)
            if  [ -z "$FILE" ]; then
                FILE=$SOUND_DIR/sine-${LEFT_FREQ}l-${RIGHT_FREQ}r-${DURATION}s.wav
            fi
            
            echo "Running in host '$(hostname)' on $(date)"
            echo "FILE=$FILE"
            echo "AUDIO_OUT=$AUDIO_OUT"
            (set -x; ffmpeg \
                    -f alsa $AUDIO_OUT \
                    -i $FILE)
            ;;


        gen2)
            if  [ -z "$FILE" ]; then
                FILE=$SOUND_DIR/sine-${LEFT_FREQ}l-${RIGHT_FREQ}r-${DURATION}s.wav
            fi
            
            echo "Running in host '$(hostname)' on $(date)"
            echo "LEFT_FREQ=$LEFT_FREQ, RIGHT_FREQ=$RIGHT_FREQ, FILE=$FILE"            
            echo "AUDIO_OUT=$AUDIO_OUT"
            echo "RGAIN=$RGAIN"
            echo "LGAIN=$LGAIN"
            echo "DURATION_CMD=$DURATION_CMD"
            (set -x; ffmpeg \
                -hide_banner -nostdin -y \
                -f lavfi -i "sine=frequency=$LEFT_FREQ$DURATION_CMD" \
                -f lavfi  -i "sine=frequency=$RIGHT_FREQ$DURATION_CMD" \
                -filter_complex "join=inputs=2[joined];[joined]aeval=$LGAIN*val(ch)|$RGAIN*val(ch)[aout]" -map "[aout]" \
                -f alsa $AUDIO_OUT)
            ;;

        gen)
            if  [ -z "$FILE" ]; then
                FILE=$SOUND_DIR/sine-${LEFT_FREQ}l-${RIGHT_FREQ}r-${DURATION}s.wav
            fi
            
            # Config command
            echo "DURATION_CMD=$DURATION_CMD"
            echo "LEFT_FREQ=$LEFT_FREQ, RIGHT_FREQ=$RIGHT_FREQ"            
            echo "AUDIO_OUT=$AUDIO_OUT"
            echo "GAIN=$GAIN"
            echo "FILE=$FILE"
            echo "MONO_OR_STEREO_CMD=$MONO_OR_STEREO_CMD"
            (set -x ; ffmpeg \
                -hide_banner -nostdin -y \
                 -f lavfi -i "sine=frequency=$LEFT_FREQ$DURATION_CMD" \
                 -f lavfi  -i "sine=frequency=$RIGHT_FREQ$DURATION_CMD"  \
                 -filter_complex "join, volume=volume=$GAIN ${MONO_OR_STEREO_CMD}[aout]" \
                 -map "[aout]" -ac 2 -f alsa $AUDIO_OUT \
                 )
            ;;
	    
        sine)
            if  [ -z "$FILE" ]; then
                FILE=$SOUND_DIR/sine-${LEFT_FREQ}l-${RIGHT_FREQ}r-${DURATION}s.wav
            fi
            
            echo "Running in host '$(hostname)' on $(date)"
            echo "LEFT_FREQ=$LEFT_FREQ, RIGHT_FREQ=$RIGHT_FREQ, FILE=$FILE"
            (set -x; ffmpeg -nostdin -y \
                    -filter_complex "aevalsrc=exprs=sin(2*PI*$LEFT_FREQ*t)|sin(2*PI*$RIGHT_FREQ*t):s=44100:d=$DURATION" \
                    -ac 2 \
                    $FILE)
            ls -ltr $FILE
            ;;
	    
        chirp-file)
            [[ -z "$START_FREQ" ]] && START_FREQ=100 && echo "Using START_FREQ=$START_FREQ" 
            [[ -z "$END_FREQ" ]] && END_FREQ=2000 && echo "Using END_FREQ=$END_FREQ" 
            [[ -z "$FILE" ]] && FILE="$SOUND_DIR/chrip-$START_FREQ-$END_FREQ-${DURATION}s.wav" && echo "Using FILE=$FILE"
            
            # ffmpeg -f lavfi -i "aevalsrc=sin(2*PI*(100*t + (1000-100)/(2*5)*t*t)):d=5:s=44100" chirp.wav
            echo "Running in host '$(hostname)' on $(date)"
            echo "START_FREQ=$START_FREQ, END_FREQ=$END_FREQ, FILE=$FILE, DURATION=$DURATION"
            (set -x; ffmpeg -nostdin -y \
                    -filter_complex "aevalsrc=sin(2*PI*($START_FREQ*t + ($END_FREQ-$START_FREQ)/(2*$DURATION)*t*t)):s=44100:d=$DURATION" \
                    -ac 2 \
                    $FILE)
            ls -ltr $FILE
            ;;
	    

        dmesg)
            MSG=$1; shift
            sudo bash -c "echo $MSG >/dev/kmsg"
            logger -p kern.notice "$MSG"
            ;;
        
        wifi-setup)
            SSID="$1"; shift
            PASSI=""
            if [  $# -ge 1 ]; then
                PASSI="$1"; shift
            fi
            
            if [ -z "$PASSI" ]; then
                log 1 "Setup wifi SSID=$SSID"
                sudo nmcli dev wifi connect "$SSID"
            else
                log 1 "Setup wifi SSID=$SSID and PASSI=$PASSI"
                sudo raspi-config nonint do_wifi_ssid_passphrase "$SSID" "$PASSI"
            fi
            ;;

        fw-download)
            # VERSION=$1; shift
            URL=$1; shift
            log 2 "fw-download URL=$URL, LOCAL_REPO=$LOCAL_REPO"
            wget_o $URL $LOCAL_REPO
            ;;
        
        fw-unpack)
            URL=$1; shift
            # VERSION=$1; shift
            log 2 "fw-upack URL=$URL, LOCAL_REPO=$LOCAL_REPO"
            unpack $URL $LOCAL_REPO
            ;;
        
        fw-pending)
            URL=$1; shift
            log 2 "fw-pending URL=$URL, LOCAL_REPO=$LOCAL_REPO"
            pending $URL $LOCAL_REPO
            ;;

        firmware)
            URL=$1; shift
            wget_o $URL $LOCAL_REPO
            unpack $URL $LOCAL_REPO
            pending $URL $LOCAL_REPO
            ;;
        
        
	    *)
	        usage
	        echo  "Unknown action: $CMD"
	        exit 3
	        ;;

    esac

done



