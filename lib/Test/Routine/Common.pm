use v5.12.0;
package Test::Routine::Common;
# ABSTRACT: a role composed by all Test::Routine roles

use Moose::Role;

=head1 OVERVIEW

Test::Routine::Common provides the C<run_test> method described in L<the docs
on writing tests in Test::Routine|Test::Routine/Writing Tests>.

=cut

use Test::Abortable 0.002 ();
use Test2::API 1.302045 ();

use namespace::autoclean;

sub BUILD {
}

sub DEMOLISH {
}

sub run_test {
  my ($self, $test) = @_;

  my $ctx = Test2::API::context();
  my ($file, $line) = @{ $test->_origin }{ qw(file line) };
  $ctx->trace->set_detail("at $file line $line");

  my $name = $test->name;

  # The method is called by name, as it always has been, and the body is what
  # runs when it's found.  A test declared inside another test's body is a
  # method on the role and not on the composed class, so the instance may not
  # have it; then the method object itself is called, with the instance as its
  # invocant.  See GH#15.
  my $body = $self->can($name)
    ? sub { $self->$name }
    : sub { $test->execute($self) };

  # Capture and return whether the test as a whole succeeded or not
  my $rc = Test::Abortable::subtest($test->description, $body);

  $ctx->release;

  return $rc;
}

1;
