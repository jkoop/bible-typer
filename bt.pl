#!/usr/bin/perl
use strict;

my $HOME = $ENV{HOME};

my $bible_path = "";
$bible_path = "/usr/share/bible-typer/bsb-ascii.txt" if -e "/usr/share/bible-typer/bsb-ascii.txt";
$bible_path = "$HOME/.bible-typer/bsb-ascii.txt" if -e "~/.bible-typer/bsb-ascii.txt";
die "Missing bsb-ascii.txt; we tried ~/.bible-typer/ and /usr/share/bible-typer/" if $bible_path eq "";

my $progress_path = "$HOME/.bible-typer/progress.tsv";
if (not -e $progress_path) {
	mkdir "$HOME/.bible-typer" or die "$HOME/.bible-typer: $!" if ! -e "$HOME/.bible-typer";
	open(my $fp, ">", $progress_path) or die "$progress_path: $!";
	print $fp "# bible-typer progress file\n# verse start	end	review interval	date of next review\n";
	close($fp);
}

my $command = $ARGV[0];
my @progress = (); # Object<"start":int,"end":int,"interval":int,"date":Date<string:YMD>>[]

if ($command eq "a" or $command eq "add") {
	my $start = $ARGV[1] or die "Missing argument.";
	my $end = $ARGV[2] // $start;
	$start = line_number_from_reference($start) or die "Bad reference: $start";
	$end = line_number_from_reference($end) or die "Bad reference: $end";

	if ($start > $end) {
		($start, $end) = ($end, $start);
	}

	my $today = shell_exec("date +%Y-%m-%d");
	chomp($today);
	
	load_progress();
	my %prog = ("start" => $start, "end" => $end, "interval" => 0, "date" => $today);
	push @progress, \%prog;
	save_progress();

	exit;
} elsif ($command eq "r" or $command eq "review") {
	load_progress();
	normalize_progress();
	my $today = shell_exec("date +%Y-%m-%d");
	chomp($today);

	foreach my $verse_group (@progress) {
		next if $verse_group->{date} gt $today;
		my $accuracy = 0;
		my $tries = 0;

		while ($accuracy < 90) {
			$tries++;
			my ($correct, $total) = review_verse_group($verse_group->{start}, $verse_group->{end});
			$accuracy = $correct / $total * 100;
			$accuracy =~ s/\..*//; # cast to string and remove every from the period, onwards
			$accuracy += 0; # cast back to an integer
			print "\033[31mYour accuracy, $accuracy%, was less than the threashold, 90%. Try again.\n\033[0m" if ($accuracy < 90);
		}

		if ($tries < 2) { # perfect score
			$verse_group->{interval}++;
			if ($verse_group->{interval} > 30) {
				$verse_group->{interval} = 30;
			}
		} elsif ($tries > 4) {
			$verse_group->{interval}--;
			if ($verse_group->{interval} < 0) {
				$verse_group->{interval} = 0;
			}
		}

		my $next_date = shell_exec("date -d " . shell_escape($verse_group->{date}) . "' +'" . shell_escape($verse_group->{interval}) . "' days' +%Y-%m-%d");
		chomp($next_date);
		$verse_group->{date} = $next_date;

		save_progress();
	}

	exit;
} elsif ($command eq "l" or $command eq "list") {
	# TODO: format a nice table or something
	print "Start\tEnd\tInterval\tNext Review\n";
	exec("grep -Ev '^\\s*#' -- " . shell_escape($progress_path));
	exit;
} elsif ($command eq "e" or $command eq "edit") {
	exec("nano " . shell_escape($progress_path));
	exit;
} else {
	# help text
	print <<'TXT'
Usage: bt COMMAND ARGS...
Commands:

a|add START END?
	Add a verse or range of verses to the list.
e|edit
	Call a text editor against the list.
l|list
	List all verses and ranges of verses in the list.
r|review
	Review all verses that are up for review.
TXT
;
	exit;
}

exit;
##########

sub shell_escape {
	my ($input) = @_;
	$input =~ s/'/'\''/g;
	return "'$input'";
}

sub line_number_from_reference {
	my ($reference) = @_;
	my $line_number = shell_exec("awk -F '\t' '{print\$1}' " . shell_escape($bible_path) . " | grep -Finx -m 1 " . shell_escape($reference));
	$line_number =~ s/:.*//;
	$line_number += 0; # cast to int
	return undef if $line_number lt 1;
	return $line_number;
}

sub shell_exec {
	my ($command_line) = @_;
	open(my $fp, "-|", $command_line) or die $!;
	my $output = do { local $/; <$fp> }; # slurp all output into a string
	close $fp;
	return $output;
}

sub load_progress {
	print "Loading...\r";
	@progress = ();
	open(my $fp, "<", $progress_path) or die $!;
	while (my $line = <$fp>) {
		next if $line =~ /^\s*#/; # a comment
		chomp($line);
		my @fields = split(/\t/, $line);
		my $start = line_number_from_reference($fields[0]) or die "Bad reference: " . $fields[0];
		my $end = line_number_from_reference($fields[1]) or die "Bad reference: " . $fields[1];
		my %prog = ("start" => $start, "end" => $end, "interval" => $fields[2] + 0, "date" => $fields[3]);
		push @progress, \%prog;
	}
	close $fp;
}

sub save_progress {
	print "Saving...\r";
	normalize_progress();
	open(my $fp, ">", $progress_path . ".next") or die $!;
	print $fp "# bible typer progress file -- https://github.com/jkoop/bible-typer\n# first verse of range\tlast\treview interval, days\tdate of next review\n";
	foreach my $row (@progress) {
		my $start = $row->{start};
		my $end = $row->{end};
		my $interval = $row->{interval};
		my $date = $row->{date};

		$start = reference_from_line_number($start);
		$end = reference_from_line_number($end);

		print $fp "$start\t$end\t$interval\t$date\n";
	}
	close($fp);
	rename($progress_path . ".next", $progress_path);
	print "\r\033[K";
}

sub reference_from_line_number {
	my ($line_number) = @_;
	my $reference = shell_exec("tail -n +" . $line_number . " " . shell_escape($bible_path) . " | awk -F '\t' '{print\$1}' | head -n 1");
	chomp($reference);
	return $reference;
}

# When two verse groups with the same review interval are exactly beside each other, combine them, keeping the earlier date.
# When two verse groups are discovered to overlap, warn, and remove the duplicate verse that has the shorter review interval.
sub normalize_progress {
	# convert existing progress to a simple list of verses, while deduplicating them
	my @verses = (); # max length: ~31,000. The Bible only has ~31,000 verses
	my $printed_warning = 0;
	foreach my $verse_group (@progress) {
		for my $verse_number ($verse_group->{start} .. $verse_group->{end}) {
			if (exists $verses[$verse_number]) { # something overlaps
				my $verse_reference = reference_from_line_number($verse_number);
				if ($printed_warning < 1) {
					print "Warning: Found duplicate verse. Removing it.\n";
					$printed_warning = 1;
				} elsif ($printed_warning < 2) {
					print "\033[1AWarning: Found duplicate verses. Removing them.\n";
					$printed_warning = 2;
				}

				# use the higher interval
				if ($verses[$verse_number]{interval} lt $verse_group->{interval}) {
					$verses[$verse_number]{interval} = $verse_group->{interval};
				}

				# use the lower date
				if ($verses[$verse_number]{date} gt $verse_group->{date}) {
					$verses[$verse_number]{date} = $verse_group->{date};
				}					
			} else { # no overlap
				my %prog = ("interval" => $verse_group->{interval}, "date" => $verse_group->{date});
				$verses[$verse_number] = \%prog;
			}
		}
	}

	# now convert the simple list back into groups
	my @groups = ();
	foreach my $verse_number (sort { $a <=> $b } keys @verses) {
		next if not exists $verses[$verse_number];
		my $verse = $verses[$verse_number];

		if (@groups) {
			my $last_group = @groups[scalar(@groups) - 1];

			if (
				# this verse comes right after the last of the last group
				$last_group->{end} eq $verse_number - 1 and
				$last_group->{interval} eq $verse->{interval}
			) {
				# add this verse to that group
				my $groups_length = scalar(@groups);
				$groups[$groups_length - 1]->{end} = $verse_number;

				# use the lower date
				if ($verse->{date} lt $groups[$groups_length - 1]->{date}) {
					$groups[$groups_length - 1]->{date} = $verse->{date};
				}					
			} else {
				my %group = ("start" => $verse_number, "end" => $verse_number, "interval" => $verse->{interval}, "date" => $verse->{date});
				push @groups, \%group;
			}
		} else {
			my %group = ("start" => $verse_number, "end" => $verse_number, "interval" => $verse->{interval}, "date" => $verse->{date});
			push @groups, \%group;
		}
	}

	@progress = @groups;
}

sub review_verse_group {
	my ($start, $end) = @_;
	my $pos = 0;
	my $correct = 0;
	my $total = 0;
	open(my $fp, "<", $bible_path) or die $!;

	while (<$fp>) {
		$pos++;
		next if $pos < $start;
		last if $pos > $end;

		my ($reference, $verse) = split("\t", $_);
		print "\033[37m" . $reference . "\033[0m\t";

		while ($verse ne "") {
			if ($verse =~ /^([^a-z]*)/i) {
				print $1;
			}

			$verse =~ s/^[^a-z]*//i;
			last if $verse eq "";

			my $verse_char = substr($verse, 0, 1);
			while (0 == 0) {
				my $char = get_char();
				$total++;
				if (lc($char) ne lc($verse_char)) {
					print "\007";
					next;
				}
				$correct++;
				last;
			}

			if ($verse =~ /^([a-z']*)/i) {
				print $1;
			}

			$verse =~ s/^[a-z']*//i;
		}
	}

	close($fp);
	return ($correct, $total);
}

sub get_char {
	system("stty -icanon -echo"); # disable line buffering and echo
	my $char = getc(STDIN); # read one character
	system("stty sane"); # Restore terminal
	return $char;
}
