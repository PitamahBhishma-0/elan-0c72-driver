/* SPDX-License-Identifier: LGPL-2.1-or-later */
#include <glib-unix.h>
#include <libfprint/fprint.h>
#include <signal.h>
#include <stdio.h>

static gboolean
cancel_trial (gpointer user_data)
{
  g_cancellable_cancel (G_CANCELLABLE (user_data));
  return G_SOURCE_CONTINUE;
}

static void
report_progress (FpDevice *device,
                 gint      completed,
                 FpPrint  *print,
                 gpointer  user_data,
                 GError   *error)
{
  (void) print;
  (void) user_data;

  if (error)
    g_print ("Try that press again: %s\n", error->message);
  else
    g_print ("Reference press %d/%d recorded. Lift and replace the same finger.\n",
             completed, fp_device_get_nr_enroll_stages (device));
}

static void
report_finger_status (FpDevice *device, GParamSpec *property, gpointer user_data)
{
  (void) property;
  (void) user_data;

  FpFingerStatusFlags status = fp_device_get_finger_status (device);
  if (status == FP_FINGER_STATUS_NEEDED)
    g_print ("Place your finger on the sensor.\n");
}

static gboolean
confirm_ready (const char *instruction)
{
  int key;

  g_print ("%s Press Enter to begin.\n", instruction);
  do
    key = getchar ();
  while (key != '\n' && key != EOF);
  return key == '\n';
}

static gboolean
run_trial (FpDevice *device, GCancellable *cancel, GError **error)
{
  static const struct {
    const char *instruction;
    gboolean expected;
  } checks[] = {
    { "Lift your finger. When ready, place the same finger in your normal unlock position.", TRUE },
    { "Lift and replace that same finger for a second verification.", TRUE },
    { "Use a different finger for this verification.", FALSE },
    { "Lift and replace the different finger for a second verification.", FALSE },
  };

  if (!confirm_ready ("Keep the sensor empty to begin reference capture. Then use your usual unlock position for every reference press."))
    return FALSE;

  g_autoptr(FpPrint) template_print = g_object_ref_sink (fp_print_new (device));
  FpPrint *result = fp_device_enroll_sync (device, template_print, cancel,
                                         report_progress, NULL, error);
  if (!result)
    return FALSE;
  g_autoptr(FpPrint) enrolled = result;

  for (size_t index = 0; index < G_N_ELEMENTS (checks); index++)
    {
      gboolean match = FALSE;
      if (!confirm_ready (checks[index].instruction))
        return FALSE;
      if (!fp_device_verify_sync (device, enrolled, cancel, NULL, NULL, &match, NULL, error))
        return FALSE;
      g_print ("Check %zu: %s (%s).\n", index + 1, match ? "match" : "no match",
               match == checks[index].expected ? "expected" : "unexpected");
      if (match != checks[index].expected)
        return FALSE;
    }

  return TRUE;
}

int
main (void)
{
  g_autoptr(FpContext) context = fp_context_new ();
  GPtrArray *devices = fp_context_get_devices (context);
  if (!devices || devices->len != 1)
    {
      g_printerr ("Expected exactly one fingerprint device in the isolated build.\n");
      return 1;
    }

  FpDevice *device = g_ptr_array_index (devices, 0);
  if (g_strcmp0 (fp_device_get_driver (device), "elanpress") != 0)
    {
      g_printerr ("The isolated ELAN driver did not claim this device.\n");
      return 1;
    }

  g_autoptr(GCancellable) cancel = g_cancellable_new ();
  g_signal_connect (device, "notify::finger-status", G_CALLBACK (report_finger_status), NULL);
  guint signal_source = g_unix_signal_add (SIGINT, cancel_trial, cancel);
  guint timeout_source = g_timeout_add_seconds (240, cancel_trial, cancel);
  g_autoptr(GError) error = NULL;
  if (!fp_device_open_sync (device, cancel, &error))
    {
      g_printerr ("Could not open the sensor: %s\n", error->message);
      g_source_remove (timeout_source);
      g_source_remove (signal_source);
      return 1;
    }

  gboolean passed = run_trial (device, cancel, &error);
  if (error)
    g_printerr ("Trial stopped: %s\n", error->message);
  g_clear_error (&error);
  if (!fp_device_close_sync (device, NULL, &error))
    {
      g_printerr ("Could not close the sensor: %s\n", error->message);
      passed = FALSE;
    }
  g_source_remove (timeout_source);
  g_source_remove (signal_source);
  g_print ("Trial samples discarded. Current Fedora enrollment and login settings were not used.\n");
  return passed ? 0 : 1;
}
