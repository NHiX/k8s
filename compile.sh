#!/bin/bash

# Script to compile hc-manager.pl into a standalone executable.
# Prerequisites: Perl and PAR::Packer (pp) must be installed.

# Name of the source script
SOURCE="hc-manager-src/hc-manager.pl"

# Output executable name
OUTPUT_LINUX="hc-manager"
OUTPUT_WINDOWS="hc-manager.exe"

# Check if pp is installed
if ! command -v pp &> /dev/null; then
    echo "Error: 'pp' command not found."
    echo "Please install PAR::Packer."
    echo "  - Debian/Ubuntu: sudo apt-get install libpar-packer-perl"
    echo "  - RHEL/CentOS: sudo yum install perl-PAR-Packer (via EPEL)"
    echo "  - Windows (Strawberry Perl): cpanm PAR::Packer"
    exit 1
fi

echo "Compiling $SOURCE..."

# Detect OS
if [[ "$OSTYPE" == "linux-gnu"* ]]; then
    echo "Detected Linux environment."
    echo "Generating Linux executable: $OUTPUT_LINUX"
    # Pack the lang directory into the executable
    # Syntax: -a "source_path;destination_path_in_par"
    pp -a "hc-manager-src/lang;lang" -o "$OUTPUT_LINUX" "$SOURCE"
    if [ $? -eq 0 ]; then
        echo "Success: $OUTPUT_LINUX created."
    else
        echo "Error: Compilation failed."
        exit 1
    fi
elif [[ "$OSTYPE" == "msys" || "$OSTYPE" == "cygwin" || "$OSTYPE" == "win32" ]]; then
    echo "Detected Windows environment."
    echo "Generating Windows executable: $OUTPUT_WINDOWS"
    # Pack the lang directory into the executable
    pp -a "hc-manager-src/lang;lang" -o "$OUTPUT_WINDOWS" "$SOURCE"
    if [ $? -eq 0 ]; then
        echo "Success: $OUTPUT_WINDOWS created."
    else
        echo "Error: Compilation failed."
        exit 1
    fi
else
    echo "Unknown environment: $OSTYPE"
    echo "Attempting generic compilation..."
    pp -a "hc-manager-src/lang;lang" -o "$OUTPUT_LINUX" "$SOURCE"
fi

echo ""
echo "Note: To compile for a different OS (e.g. Windows from Linux), you generally need to run this script on that OS."
echo "      Cross-compilation with pp is complex and requires pre-built PAR::Packer binaries for the target."
