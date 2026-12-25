use strict;
use warnings;
my ($dir,$destination) = @ARGV;
my $data = '';
for my $file (qw(icp4:16x16 icp5:32x32 icp6:32x32@2x ic07:128x128 ic08:256x256 ic09:512x512 ic10:512x512@2x ic11:16x16@2x ic12:32x32@2x ic13:128x128@2x ic14:256x256@2x)) {
    my ($type,$name) = split /:/, $file;
    open my $handle, '<:raw', "$dir/icon_$name.png" or die $!;
    local $/;
    my $raw = <$handle>;
    die "invalid png" unless substr($raw,1,3) eq 'PNG';
    $data .= pack('a4N',$type,8+length($raw)).$raw;
}
open my $out, '>:raw', $destination or die $!;
print $out pack('a4N','icns',8+length($data)).$data;
close $out or die $!;
