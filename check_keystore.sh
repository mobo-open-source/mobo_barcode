#!/bin/bash
# Share this script with your colleagues at Cybrosys
# They should run it on their machine to find the matching keystore
# Usage: bash check_keystore.sh

TARGET="89:1E:39:74:CE:12:21:0F:21:AA:0D:0C:01:E3:56:86:5C:96:43:7B:9C:05:3B:6B:9D:B4:83:E2:B5:EC:27:F4"

echo "============================================"
echo "  Searching for keystore matching:"
echo "  $TARGET"
echo "============================================"
echo ""

FOUND=false

# Find all keystore files
find "$HOME" -type f \( -name "*.jks" -o -name "*.keystore" \) 2>/dev/null | while read ks; do
    for pass in "cybrosys" "android" "mobo_barcode" "password" "123456" "12345678" "changeit" "upload" "mobo"; do
        result=$(keytool -list -v -keystore "$ks" -storepass "$pass" 2>/dev/null | grep "SHA256:")
        if [ -n "$result" ]; then
            fp=$(echo "$result" | sed 's/.*SHA256: //')
            if [ "$fp" = "$TARGET" ]; then
                echo "*** MATCH FOUND! ***"
                echo "File:     $ks"
                echo "Password: $pass"
                echo ""
                echo "Please share this keystore file with the mobo-barcode team!"
            else
                echo "No match: $ks ($pass)"
            fi
            break
        fi
    done
done

echo ""
echo "Search complete."
