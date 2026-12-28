# Accept exactly the generator's alphabet and length, with no line terminator.
# Keep the password out of shell variables, arguments and BIRD symbols.
NR == 1 && RT == "" && /^[A-Za-z0-9]{48}$/ { valid = 1 }
END {
    if (NR != 1 || !valid) exit 1
    printf "password \"%s\";\n", $0
}
