import {
  Accordion,
  Alert,
  Button,
  Code,
  CopyButton,
  Group,
  Paper,
  Select,
  Stack,
  Text,
  Title,
} from '@mantine/core';
import { useState } from 'react';
import { connectionSettings, type Session } from './model';
import { CopyValue, PageHeading, cloudGuideUrl } from './shared';

export function Integration({ session }: { session: Session }) {
  return (
    <Stack gap="lg">
      <PageHeading
        title="Integration guide"
        description="Review an existing OpenID Connect integration."
      />
      <AgentIntegration />
      <Paper withBorder p="xl">
        <Stack gap="lg">
          <Title order={2} size="h4">
            Verify an existing connection
          </Title>
          <GuideStep number="01" title="Check the registration">
            Verify the project, environment, instance, exact callback URL, and
            expiry against the approved record.
          </GuideStep>
          <GuideStep number="02" title="Check your OIDC library">
            Compare the issuer, client ID, callback, and scopes with the
            application’s connection settings.
          </GuideStep>
          <GuideStep number="03" title="Sign in and create a session">
            Use authorization code with S256 PKCE, random state, and nonce.
            Validate token signature, issuer, audience, nonce, and expiry before
            creating your application's session.
          </GuideStep>
          <CopyValue label="Issuer" value={session.issuer} />
          <CopyValue
            label="Discovery URL"
            value={`${session.issuer}/.well-known/openid-configuration`}
          />
        </Stack>
      </Paper>
      <Accordion variant="separated">
        <Accordion.Item value="profile">
          <Accordion.Control>Supported connection profile</Accordion.Control>
          <Accordion.Panel>
            <Text size="sm">
              Public clients using authorization code + S256 PKCE, with scopes
              openid email profile and token_endpoint_auth_method=none. Refresh,
              password, and implicit grants are not supported. Each application
              owns its permissions and session.
            </Text>
          </Accordion.Panel>
        </Accordion.Item>
        <Accordion.Item value="callbacks">
          <Accordion.Control>
            Callbacks and registration lifetime
          </Accordion.Control>
          <Accordion.Panel>
            <Text size="sm">
              Production callbacks require HTTPS. Nonproduction supports exact
              localhost ports. No wildcards, query strings, or fragments. Leases
              last at most 366 days in production and seven days in
              nonproduction. Check expiry before testing.
            </Text>
          </Accordion.Panel>
        </Accordion.Item>
      </Accordion>
      <Alert color="indigo" title="Independent by design">
        Identify users by issuer and subject, never email alone. Keep tokens out
        of URLs and persistent browser storage.
      </Alert>
    </Stack>
  );
}

function GuideStep({
  number,
  title,
  children,
}: {
  number: string;
  title: string;
  children: string;
}) {
  return (
    <Group align="flex-start" wrap="nowrap" gap="lg">
      <Text c="indigo" fw={700} size="sm" pt={2}>
        {number}
      </Text>
      <Stack gap={4}>
        <Text fw={650} size="sm">
          {title}
        </Text>
        <Text size="sm" c="dimmed">
          {children}
        </Text>
      </Stack>
    </Group>
  );
}

export function ConnectionSettings({
  issuer,
  id,
  callbacks,
}: {
  issuer: string;
  id: string;
  callbacks: string[];
}) {
  callbacks = [...new Set(callbacks)];
  const [selected, setSelected] = useState<string | null>(null);
  const callback =
    selected && callbacks.includes(selected) ? selected : (callbacks[0] ?? '');
  const settings = connectionSettings(issuer, id, callback);
  return (
    <Stack gap="sm">
      <Group justify="space-between">
        <Text fw={650} size="sm">
          Connection settings
        </Text>
        <CopyButton value={settings}>
          {({ copy, copied }) => (
            <Button variant="light" size="xs" onClick={copy}>
              {copied ? 'Copied' : 'Copy .env'}
            </Button>
          )}
        </CopyButton>
      </Group>
      {callbacks.length > 1 && (
        <Select
          label="Callback URL"
          data={callbacks}
          value={callback}
          onChange={setSelected}
          allowDeselect={false}
        />
      )}
      <Code id="settings" block>
        {settings}
      </Code>
      <Text size="xs" c="dimmed">
        Use authorization code + S256 PKCE, state, and nonce.{' '}
        <Text component="a" href="#integration" inherit c="indigo">
          Read the integration guide
        </Text>
      </Text>
    </Stack>
  );
}

function AgentIntegration() {
  return (
    <Alert title="Shared registration is frozen" color="indigo">
      New projects manage their own identity providers. Use local fixtures for
      registration tests.{' '}
      <Text component="a" href={cloudGuideUrl} inherit>
        Read the cloud operations guide.
      </Text>
    </Alert>
  );
}
